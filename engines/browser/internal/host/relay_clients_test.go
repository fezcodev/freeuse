package host

import (
	"bytes"
	"context"
	"errors"
	"io"
	"log/slog"
	"net"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/ifuryst/open-browser-use/internal/wire"
)

// One client's oversized request, slow reading or stop must not reach the others.

type relayFixture struct {
	relay    *Relay
	path     string
	fromHost net.Conn // what the extension receives
	toHost   net.Conn // what the extension sends
	served   chan error
}

func startRelay(t *testing.T, adjust func(*Relay)) *relayFixture {
	t.Helper()
	fromHost, stdout := net.Pipe()
	stdin, toHost := net.Pipe()
	dir := shortSocketDir(t)
	path := filepath.Join(dir, "obu.sock")
	relay := NewRelay(Config{SocketDir: dir, SocketPath: path, Logger: slog.New(slog.NewTextHandler(io.Discard, nil))}, stdin, stdout)
	if adjust != nil {
		adjust(relay)
	}
	f := &relayFixture{relay: relay, path: path, fromHost: fromHost, toHost: toHost, served: make(chan error, 1)}
	ctx, cancel := context.WithCancel(context.Background())
	go func() { f.served <- relay.Serve(ctx) }()
	t.Cleanup(func() {
		cancel()
		for _, conn := range []net.Conn{fromHost, stdout, stdin, toHost} {
			_ = conn.Close()
		}
	})
	waitForSocket(t, path)
	return f
}

func (f *relayFixture) dial(t *testing.T) net.Conn {
	t.Helper()
	conn, err := net.Dial("unix", f.path)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = conn.Close() })
	_ = conn.SetDeadline(time.Now().Add(10 * time.Second))
	return conn
}

// send writes one message as the extension and fails when the relay does not take it at once.
func (f *relayFixture) send(t *testing.T, value any) {
	t.Helper()
	_ = f.toHost.SetWriteDeadline(time.Now().Add(2 * time.Second))
	if err := wire.WriteJSON(f.toHost, value); err != nil {
		t.Fatalf("the relay is blocked: %v", err)
	}
}

// request sends a request as a client and returns the message that the extension receives.
func (f *relayFixture) request(t *testing.T, client net.Conn, params any) []byte {
	t.Helper()
	if err := wire.WriteJSON(client, map[string]any{"jsonrpc": "2.0", "id": 7, "method": "m", "params": params}); err != nil {
		t.Fatal(err)
	}
	_ = f.fromHost.SetReadDeadline(time.Now().Add(2 * time.Second))
	payload, err := wire.ReadFrame(f.fromHost, 0)
	if err != nil {
		t.Fatalf("the extension got no request: %v", err)
	}
	return payload
}

func (f *relayFixture) answer(t *testing.T, request []byte, result any) {
	t.Helper()
	id := string(request[bytes.Index(request, []byte("obu:")):])
	f.send(t, map[string]any{"jsonrpc": "2.0", "id": id[:strings.IndexByte(id, '"')], "result": result})
}

func (f *relayFixture) ping(t *testing.T, client net.Conn) {
	t.Helper()
	f.answer(t, f.request(t, client, nil), "pong")
	readResult(t, client, "pong")
}

func (f *relayFixture) events(t *testing.T, count int) {
	t.Helper()
	for range count {
		f.send(t, map[string]any{"jsonrpc": "2.0", "method": "onCDPEvent", "params": strings.Repeat("e", 1000)})
	}
}

func readResult(t *testing.T, reader io.Reader, want string) {
	t.Helper()
	for {
		var message map[string]any
		if err := wire.ReadJSON(reader, &message); err != nil {
			t.Fatal(err)
		}
		if message["method"] != nil {
			continue
		}
		if message["id"] != float64(7) || message["result"] != want {
			t.Fatalf("unexpected answer with id %v, error %v", message["id"], message["error"])
		}
		return
	}
}

func waitForNoClients(t *testing.T, relay *Relay) {
	t.Helper()
	waitForNoPending(t, relay)
	waitFor(t, relay, func() bool { return len(relay.clients) == 0 })
}

func waitForNoPending(t *testing.T, relay *Relay) {
	t.Helper()
	waitFor(t, relay, func() bool { return len(relay.pending) == 0 })
}

func waitFor(t *testing.T, relay *Relay, reached func() bool) {
	t.Helper()
	for deadline := time.Now().Add(5 * time.Second); time.Now().Before(deadline); time.Sleep(5 * time.Millisecond) {
		relay.mu.Lock()
		ok := reached()
		relay.mu.Unlock()
		if ok {
			return
		}
	}
	t.Fatal("the relay still keeps the client or its requests")
}

func TestRequestOverTheBrowserLimitFailsOnlyForItsCaller(t *testing.T) {
	f := startRelay(t, nil)
	client, other := f.dial(t), f.dial(t)
	overhead := len(f.request(t, client, ""))

	largest := f.request(t, client, strings.Repeat("x", 1024*1024-overhead))
	if len(largest) != 1024*1024 {
		t.Fatalf("the extension got %d bytes, want exactly 1 MiB", len(largest))
	}
	if err := wire.WriteJSON(client, map[string]any{"jsonrpc": "2.0", "id": 7, "method": "m", "params": strings.Repeat("x", 1024*1024-overhead+1)}); err != nil {
		t.Fatal(err)
	}
	var refused struct {
		ID    int
		Error struct{ Message string }
	}
	if err := wire.ReadJSON(client, &refused); err != nil {
		t.Fatal(err)
	}
	if refused.ID != 7 || !strings.Contains(refused.Error.Message, "1048577 bytes") || !strings.Contains(refused.Error.Message, "smaller parts") {
		t.Fatalf("unhelpful answer: %+v", refused)
	}
	// Nothing of the refused request reached the extension: the next message is the ping.
	f.ping(t, other)
	f.ping(t, client)
}

func TestClientThatStopsReadingBlocksNobodyAndIsDropped(t *testing.T) {
	f := startRelay(t, func(r *Relay) { r.stallTimeout = 300 * time.Millisecond })
	stuck := f.dial(t)
	waitForClients(t, f.relay, 1)
	request := f.request(t, stuck, nil)
	f.events(t, 400) // more than a socket buffer
	f.answer(t, request, strings.Repeat("a", 5*1024*1024))
	other := f.dial(t)
	f.ping(t, other)
	_ = other.Close()
	waitForNoClients(t, f.relay)

	// The dropped client finds whole messages, then a cut one, and never a wrong one.
	for {
		var message map[string]any
		err := wire.ReadJSON(stuck, &message)
		if errors.Is(err, io.ErrUnexpectedEOF) || errors.Is(err, io.EOF) {
			return
		}
		if err != nil || message["method"] != "onCDPEvent" {
			t.Fatalf("message %v, error %v", message["method"], err)
		}
	}
}

func TestSlowClientKeepsItsLargeAnswerAndBlocksNobody(t *testing.T) {
	f := startRelay(t, func(r *Relay) { r.stallTimeout = 500 * time.Millisecond })
	slow, other := f.dial(t), f.dial(t)
	want := strings.Repeat("a", 8*1024*1024)
	f.answer(t, f.request(t, slow, nil), want)

	var got bytes.Buffer
	started := time.Now()
	for got.Len() < len(want) {
		time.Sleep(50 * time.Millisecond)
		if _, err := io.CopyN(&got, slow, int64(min(320*1024, len(want)-got.Len()))); err != nil {
			t.Fatalf("dropped after %v and %d bytes: %v", time.Since(started), got.Len(), err)
		}
		f.events(t, 1)
		f.ping(t, other)
	}
	if took := time.Since(started); took < 2*f.relay.stallTimeout {
		t.Fatalf("read in %v, too fast to test a slow client", took)
	}
	readResult(t, io.MultiReader(&got, slow), want)
}

func TestClientWithTooLargeBacklogIsDropped(t *testing.T) {
	f := startRelay(t, func(r *Relay) { r.maxBacklog = 4 * 1024 * 1024 })
	stuck := f.dial(t)
	waitForClients(t, f.relay, 1)
	// One message may exceed the limit when nothing else waits.
	f.answer(t, f.request(t, stuck, nil), strings.Repeat("a", 5*1024*1024))
	start := make([]byte, 1000)
	if _, err := io.ReadFull(stuck, start); err != nil {
		t.Fatal(err)
	}
	f.events(t, 1)
	waitForNoClients(t, f.relay)
	if _, err := wire.ReadFrame(io.MultiReader(bytes.NewReader(start), stuck), 0); !errors.Is(err, io.ErrUnexpectedEOF) {
		t.Fatalf("a client dropped in the middle of a message got %v", err)
	}
}

func TestLateAnswerForAClosedClientReachesNobody(t *testing.T) {
	f := startRelay(t, nil)
	gone, other := f.dial(t), f.dial(t)
	request := f.request(t, gone, nil)
	_ = gone.Close()
	waitForNoPending(t, f.relay)
	f.answer(t, request, "late")
	f.ping(t, other)
}

func TestQueuedAnswerArrivesWhenTheBrowserDisconnects(t *testing.T) {
	f := startRelay(t, nil)
	client, stuck := f.dial(t), f.dial(t)
	want := strings.Repeat("a", 5*1024*1024)
	f.answer(t, f.request(t, stuck, nil), want)
	f.answer(t, f.request(t, client, nil), want)
	_ = f.toHost.Close()
	readResult(t, client, want)
	select {
	case <-f.served:
	case <-time.After(drainTimeout + 2*time.Second):
		t.Fatal("a stuck client keeps the relay from stopping")
	}
}
