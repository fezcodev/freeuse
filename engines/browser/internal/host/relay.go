package host

import (
	"context"
	"crypto/rand"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net"
	"os"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/ifuryst/open-browser-use/internal/wire"
)

const NativeHostName = "dev.fezco.freeuse"

const requestIDPrefix = "obu:"

const (
	// Chromium closes the native host when a message to the extension is longer.
	maxExtensionMessage = 1024 * 1024
	// A client that takes nothing for this long is dropped. Every client that
	// waits for an answer reads all the time, so a slow one is not affected.
	clientStallTimeout = 30 * time.Second
	// Room for one answer of the largest size and as much in events.
	maxClientBacklog = 2 * wire.DefaultMaxFrame
	// How long a closing relay waits for clients to take their last answers.
	drainTimeout = time.Second
)

var errClientBacklog = errors.New("client reads too slowly")

var DefaultSocketDir = defaultSocketDir()

type Config struct {
	SocketDir  string
	SocketPath string
	Logger     *slog.Logger
}

type Relay struct {
	config Config
	logger *slog.Logger

	stdin  io.Reader
	stdout io.Writer

	listener net.Listener

	mu        sync.Mutex
	clients   map[int64]*clientConn
	pending   map[string]pendingRequest
	nextID    atomic.Int64
	nextReqID atomic.Int64
	writeMu   sync.Mutex

	stallTimeout time.Duration
	maxBacklog   int
}

// clientConn queues messages for its own writer, so that a client that reads
// slowly or not at all never holds up the relay.
type clientConn struct {
	id   int64
	conn net.Conn
	done chan struct{}

	mu      sync.Mutex
	changed *sync.Cond
	queue   [][]byte
	backlog int // bytes not yet taken, including the message being written
	closing bool
}

type pendingRequest struct {
	client     *clientConn
	originalID any
}

type ActiveSocketRecord struct {
	SocketPath string    `json:"socketPath"`
	PID        int       `json:"pid"`
	StartedAt  time.Time `json:"startedAt"`
}

func NewRelay(config Config, stdin io.Reader, stdout io.Writer) *Relay {
	logger := config.Logger
	if logger == nil {
		logger = slog.New(slog.NewTextHandler(os.Stderr, nil))
	}
	return &Relay{
		config:  config,
		logger:  logger,
		stdin:   stdin,
		stdout:  stdout,
		clients: make(map[int64]*clientConn),
		pending: make(map[string]pendingRequest),

		stallTimeout: clientStallTimeout,
		maxBacklog:   maxClientBacklog,
	}
}

func (r *Relay) SocketPath() string {
	if r.config.SocketPath != "" {
		return r.config.SocketPath
	}
	return filepath.Join(socketDir(r.config.SocketDir), fmt.Sprintf("%s.sock", randomID()))
}

func (r *Relay) Serve(ctx context.Context) error {
	socketPath := r.SocketPath()
	if err := os.MkdirAll(filepath.Dir(socketPath), 0o700); err != nil {
		return err
	}
	_ = os.Remove(socketPath)
	listener, err := net.Listen("unix", socketPath)
	if err != nil {
		return fmt.Errorf("listen unix socket %q (path length %d): %w", socketPath, len(socketPath), err)
	}
	r.listener = listener
	if err := os.Chmod(socketPath, 0o600); err != nil {
		_ = listener.Close()
		return err
	}
	if err := WriteActiveSocketRecord(r.config.SocketDir, socketPath); err != nil {
		_ = listener.Close()
		return err
	}
	r.logger.Info("FreeUse native host listening", "socket", socketPath)

	errCh := make(chan error, 2)
	go func() { errCh <- r.acceptLoop(ctx) }()
	go func() { errCh <- r.readExtensionLoop() }()
	go func() {
		<-ctx.Done()
		_ = listener.Close()
	}()

	err = <-errCh
	_ = listener.Close()
	_ = os.Remove(socketPath)
	_ = RemoveActiveSocketRecord(r.config.SocketDir, socketPath)
	r.closeClients()
	if errors.Is(err, net.ErrClosed) || errors.Is(err, io.EOF) || errors.Is(err, context.Canceled) {
		return nil
	}
	return err
}

func (r *Relay) acceptLoop(ctx context.Context) error {
	for {
		conn, err := r.listener.Accept()
		if err != nil {
			if ctx.Err() != nil {
				return ctx.Err()
			}
			return err
		}
		id := r.nextID.Add(1)
		client := newClientConn(id, conn)
		r.mu.Lock()
		r.clients[id] = client
		r.mu.Unlock()
		go r.writeClientLoop(client)
		go r.readClientLoop(client)
	}
}

func (r *Relay) readClientLoop(client *clientConn) {
	defer func() {
		client.close()
		r.mu.Lock()
		delete(r.clients, client.id)
		for requestID, pending := range r.pending {
			if pending.client == client {
				delete(r.pending, requestID)
			}
		}
		r.mu.Unlock()
	}()

	for {
		payload, err := wire.ReadFrame(client.conn, wire.DefaultMaxFrame)
		if err != nil {
			return
		}
		forwarded, hostID, originalID, err := r.rewriteClientRequest(payload)
		if err != nil {
			r.writeClientError(client, nil, err)
			continue
		}
		if hostID != "" {
			r.mu.Lock()
			r.pending[hostID] = pendingRequest{client: client, originalID: originalID}
			r.mu.Unlock()
		}
		if err := r.writeExtension(forwarded); err != nil {
			if hostID != "" {
				r.mu.Lock()
				delete(r.pending, hostID)
				r.mu.Unlock()
			}
			r.writeClientError(client, originalID, err)
		}
	}
}

func (r *Relay) writeClientLoop(client *clientConn) {
	defer close(client.done)
	defer client.close()
	for {
		payload, ok := client.next()
		if !ok {
			return
		}
		if err := wire.WriteFrame(stallWriter{client.conn, r.stallTimeout}, payload); err != nil {
			if errors.Is(err, os.ErrDeadlineExceeded) {
				r.logger.Warn("dropped a client that stopped reading", "client", client.id)
			}
			return
		}
		client.taken(len(payload))
	}
}

func (r *Relay) readExtensionLoop() error {
	for {
		payload, err := wire.ReadFrame(r.stdin, wire.DefaultMaxFrame)
		if err != nil {
			return err
		}
		if err := r.dispatchExtensionPayload(payload); err != nil {
			r.logger.Warn("failed to dispatch extension payload", "error", err)
		}
	}
}

func (r *Relay) rewriteClientRequest(payload []byte) ([]byte, string, any, error) {
	var message map[string]any
	if err := json.Unmarshal(payload, &message); err != nil {
		return nil, "", nil, err
	}
	id, hasID := message["id"]
	if !hasID {
		return payload, "", nil, nil
	}
	hostID := requestIDPrefix + strconv.FormatInt(r.nextReqID.Add(1), 10)
	message["id"] = hostID
	forwarded, err := json.Marshal(message)
	return forwarded, hostID, id, err
}

func (r *Relay) dispatchExtensionPayload(payload []byte) error {
	var message map[string]any
	if err := json.Unmarshal(payload, &message); err != nil {
		return err
	}
	id, hasID := message["id"].(string)
	if hasID {
		r.mu.Lock()
		pending, ok := r.pending[id]
		if ok {
			delete(r.pending, id)
		}
		r.mu.Unlock()
		if ok {
			message["id"] = pending.originalID
			rewritten, err := json.Marshal(message)
			if err != nil {
				return err
			}
			return pending.client.enqueue(rewritten, r.maxBacklog)
		}
		if strings.HasPrefix(id, requestIDPrefix) {
			return nil // The client that asked is gone, and the answer is not for the others.
		}
	}
	r.broadcast(payload)
	return nil
}

func (r *Relay) writeExtension(payload []byte) error {
	if len(payload) > maxExtensionMessage {
		return fmt.Errorf("request not sent: it is %d bytes as JSON, and the browser accepts at most %d per request. "+
			"Send the data in smaller parts, for example with several Runtime.evaluate calls that each append to a variable in the page. "+
			"To upload a local file, pass its path to set_file_chooser_files instead of its content",
			len(payload), maxExtensionMessage)
	}
	r.writeMu.Lock()
	defer r.writeMu.Unlock()
	return wire.WriteFrame(r.stdout, payload)
}

func (r *Relay) writeClientError(client *clientConn, id any, err error) {
	if id == nil {
		id = nil
	}
	payload, marshalErr := json.Marshal(map[string]any{
		"jsonrpc": "2.0",
		"id":      id,
		"error": map[string]any{
			"code":    -32000,
			"message": err.Error(),
		},
	})
	if marshalErr == nil {
		_ = client.enqueue(payload, r.maxBacklog)
	}
}

func (r *Relay) broadcast(payload []byte) {
	r.mu.Lock()
	clients := make([]*clientConn, 0, len(r.clients))
	for _, client := range r.clients {
		clients = append(clients, client)
	}
	r.mu.Unlock()
	for _, client := range clients {
		if err := client.enqueue(payload, r.maxBacklog); errors.Is(err, errClientBacklog) {
			r.logger.Warn("dropped a client", "client", client.id, "error", err)
		}
	}
}

func (r *Relay) closeClients() {
	r.mu.Lock()
	clients := make([]*clientConn, 0, len(r.clients))
	for _, client := range r.clients {
		clients = append(clients, client)
	}
	r.clients = make(map[int64]*clientConn)
	r.pending = make(map[string]pendingRequest)
	r.mu.Unlock()
	for _, client := range clients {
		client.finish()
	}
	timeout := time.After(drainTimeout)
	for _, client := range clients {
		select {
		case <-client.done:
		case <-timeout:
			for _, client := range clients {
				client.close()
			}
			return
		}
	}
}

func newClientConn(id int64, conn net.Conn) *clientConn {
	client := &clientConn{id: id, conn: conn, done: make(chan struct{})}
	client.changed = sync.NewCond(&client.mu)
	return client
}

// enqueue never blocks. A client whose backlog would exceed the limit is closed.
func (c *clientConn) enqueue(payload []byte, limit int) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.closing {
		return net.ErrClosed
	}
	if c.backlog > 0 && c.backlog+len(payload) > limit {
		c.closeLocked()
		return errClientBacklog
	}
	c.queue = append(c.queue, payload)
	c.backlog += len(payload)
	c.changed.Signal()
	return nil
}

// next waits for a message. It returns false once the client is closing and the queue is empty.
func (c *clientConn) next() ([]byte, bool) {
	c.mu.Lock()
	defer c.mu.Unlock()
	for len(c.queue) == 0 && !c.closing {
		c.changed.Wait()
	}
	if len(c.queue) == 0 {
		return nil, false
	}
	payload := c.queue[0]
	c.queue[0] = nil
	c.queue = c.queue[1:]
	return payload, true
}

func (c *clientConn) taken(bytes int) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.backlog -= bytes
}

// finish accepts no more messages and lets the writer close the connection after the queued ones.
func (c *clientConn) finish() {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.closing = true
	c.changed.Signal()
}

func (c *clientConn) close() {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.closeLocked()
}

func (c *clientConn) closeLocked() {
	c.closing = true
	c.queue = nil
	c.changed.Signal()
	_ = c.conn.Close()
}

// stallWriter fails when the reader takes nothing for the timeout, however long the whole write takes.
type stallWriter struct {
	conn    net.Conn
	timeout time.Duration
}

func (w stallWriter) Write(payload []byte) (int, error) {
	const chunk = 64 * 1024
	written := 0
	for written < len(payload) {
		if err := w.conn.SetWriteDeadline(time.Now().Add(w.timeout)); err != nil {
			return written, err
		}
		n, err := w.conn.Write(payload[written:min(written+chunk, len(payload))])
		written += n
		if err != nil && (n == 0 || !errors.Is(err, os.ErrDeadlineExceeded)) {
			return written, err
		}
	}
	return written, nil
}

func socketDir(configured string) string {
	if configured != "" {
		return configured
	}
	return DefaultSocketDir
}

func defaultSocketDir() string {
	if runtime.GOOS == "windows" {
		return filepath.Join(os.TempDir(), "freeuse")
	}
	home, err := os.UserHomeDir()
	if err != nil || !filepath.IsAbs(home) {
		// Never fall back to a shared socket directory or the working directory.
		return filepath.Join(os.DevNull, "freeuse")
	}
	return filepath.Join(home, ".freeuse", "run")
}

func ActiveSocketRecordPath(configuredDir string) string {
	return filepath.Join(socketDir(configuredDir), "active.json")
}

func WriteActiveSocketRecord(configuredDir string, socketPath string) error {
	dir := socketDir(configuredDir)
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	record := ActiveSocketRecord{
		SocketPath: socketPath,
		PID:        os.Getpid(),
		StartedAt:  time.Now().UTC(),
	}
	payload, err := json.MarshalIndent(record, "", "  ")
	if err != nil {
		return err
	}
	path := ActiveSocketRecordPath(configuredDir)
	if err := os.WriteFile(path, append(payload, '\n'), 0o600); err != nil {
		return err
	}
	return os.Chmod(path, 0o600)
}

func ReadActiveSocketRecord(configuredDir string) (ActiveSocketRecord, error) {
	payload, err := os.ReadFile(ActiveSocketRecordPath(configuredDir))
	if err != nil {
		return ActiveSocketRecord{}, err
	}
	var record ActiveSocketRecord
	if err := json.Unmarshal(payload, &record); err != nil {
		return ActiveSocketRecord{}, err
	}
	if record.SocketPath == "" {
		return ActiveSocketRecord{}, errors.New("active socket record has empty socketPath")
	}
	return record, nil
}

func RemoveActiveSocketRecord(configuredDir string, socketPath string) error {
	record, err := ReadActiveSocketRecord(configuredDir)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return nil
		}
		return err
	}
	if record.SocketPath != socketPath {
		return nil
	}
	return os.Remove(ActiveSocketRecordPath(configuredDir))
}

func randomID() string {
	var bytes [16]byte
	if _, err := rand.Read(bytes[:]); err != nil {
		return fmt.Sprintf("%d-%d", os.Getpid(), time.Now().UnixNano())
	}
	bytes[6] = (bytes[6] & 0x0f) | 0x40
	bytes[8] = (bytes[8] & 0x3f) | 0x80
	return fmt.Sprintf(
		"%08x-%04x-%04x-%04x-%012x",
		bytes[0:4],
		bytes[4:6],
		bytes[6:8],
		bytes[8:10],
		bytes[10:16],
	)
}
