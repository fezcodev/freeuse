package main

import (
	"bytes"
	"encoding/json"
	"net"
	"os"
	"path/filepath"
	"reflect"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/ifuryst/open-browser-use/internal/wire"
)

func TestMCPInitializeAndListTools(t *testing.T) {
	server := newMCPServer(socketOptions{socketDir: t.TempDir(), timeout: time.Second})
	input := strings.Join([]string{
		`{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"test","version":"0"}}}`,
		`{"jsonrpc":"2.0","method":"notifications/initialized"}`,
		`{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}`,
		"",
	}, "\n")
	var output bytes.Buffer

	if err := server.serve(strings.NewReader(input), &output); err != nil {
		t.Fatal(err)
	}

	responses := decodeMCPResponses(t, output.Bytes())
	if len(responses) != 2 {
		t.Fatalf("expected initialize and tools/list responses, got %#v", responses)
	}
	initializeResult, _ := responses[0]["result"].(map[string]any)
	if initializeResult["protocolVersion"] != mcpProtocolVersion {
		t.Fatalf("expected protocol version %q, got %#v", mcpProtocolVersion, initializeResult["protocolVersion"])
	}
	capabilities, _ := initializeResult["capabilities"].(map[string]any)
	if _, ok := capabilities["tools"].(map[string]any); !ok {
		t.Fatalf("expected tools capability, got %#v", capabilities)
	}

	listResult, _ := responses[1]["result"].(map[string]any)
	tools, _ := listResult["tools"].([]any)
	if len(tools) == 0 {
		t.Fatalf("expected tools/list to return tools, got %#v", listResult)
	}
	names := map[string]bool{}
	for _, rawTool := range tools {
		tool, _ := rawTool.(map[string]any)
		name, _ := tool["name"].(string)
		names[name] = true
		if _, ok := tool["inputSchema"].(map[string]any); !ok {
			t.Fatalf("expected tool %q to include inputSchema, got %#v", name, tool)
		}
	}
	for _, name := range []string{"user_tabs", "open_tab", "close_tab", "cdp", "run_action_plan"} {
		if !names[name] {
			t.Fatalf("expected MCP tools to include %q, got %#v", name, names)
		}
	}
}

func TestMCPCloseTabTimeoutAndAutoFocus(t *testing.T) {
	socketDir, err := os.MkdirTemp("/tmp", "obu-mcp-rel-")
	if err != nil {
		t.Fatal(err)
	}
	defer os.RemoveAll(socketDir)
	socketPath := filepath.Join(socketDir, "browser.sock")
	listener, err := net.Listen("unix", socketPath)
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()

	var recorded []map[string]any
	serverDone := make(chan error, 1)
	go func() {
		defer func() { serverDone <- nil }()
		for {
			conn, err := listener.Accept()
			if err != nil {
				return
			}
			var request map[string]any
			if err := wire.ReadJSON(conn, &request); err != nil {
				_ = conn.Close()
				return
			}
			recorded = append(recorded, request)
			method, _ := request["method"].(string)
			var result any = map[string]any{"ok": true}
			switch method {
			case "createTab":
				result = map[string]any{"id": 55, "url": "about:blank"}
			case "claimUserTab":
				result = map[string]any{"id": 77, "url": "https://example.com"}
			case "closeTab":
				result = map[string]any{"closed": true, "tabId": 77}
			}
			_ = wire.WriteJSON(conn, map[string]any{
				"jsonrpc": "2.0",
				"id":      request["id"],
				"result":  result,
			})
			_ = conn.Close()
		}
	}()

	server := newMCPServer(socketOptions{
		socketPath:         socketPath,
		timeout:            time.Second,
		autoFocusEmulation: true,
	})
	input := strings.Join([]string{
		`{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"open_tab","arguments":{}}}`,
		`{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"cdp","arguments":{"method":"Runtime.evaluate","params":{"expression":"1+1"},"timeout_ms":15000}}}`,
		`{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"cdp","arguments":{"method":"Runtime.evaluate","params":{"expression":"1+1"},"timeout_ms":25000}}}`,
		`{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"claim_tab","arguments":{"tab_id":77}}}`,
		`{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"close_tab","arguments":{}}}`,
		"",
	}, "\n")
	var output bytes.Buffer
	if err := server.serve(strings.NewReader(input), &output); err != nil {
		t.Fatal(err)
	}
	_ = listener.Close()
	<-serverDone

	responses := decodeMCPResponses(t, output.Bytes())
	if len(responses) != 5 {
		t.Fatalf("expected 5 responses, got %d", len(responses))
	}
	// id=3 (timeout_ms: 25000 > 20000) must fail validation
	res3, _ := responses[2]["result"].(map[string]any)
	if res3["isError"] != true {
		t.Fatalf("expected timeout_ms=25000 to return tool error, got %#v", res3)
	}

	var sawOpenFocus, sawClaimFocus, sawTimeout15000, sawCloseTab bool
	for _, req := range recorded {
		method, _ := req["method"].(string)
		params, _ := req["params"].(map[string]any)
		if method == "executeCdp" {
			cdpMethod, _ := params["method"].(string)
			target, _ := params["target"].(map[string]any)
			tabID, _ := numberAsInt(target["tabId"])
			if cdpMethod == "Emulation.setFocusEmulationEnabled" && tabID == 55 {
				sawOpenFocus = params["automatic"] == true
			}
			if cdpMethod == "Emulation.setFocusEmulationEnabled" && tabID == 77 {
				sawClaimFocus = params["automatic"] == true
			}
			if cdpMethod == "Runtime.evaluate" {
				if ms, ok := numberAsInt(params["timeoutMs"]); ok && ms == 15000 {
					sawTimeout15000 = true
				}
			}
		}
		if method == "closeTab" {
			if tabID, ok := numberAsInt(params["tabId"]); ok && tabID == 77 {
				sawCloseTab = true
			}
		}
	}
	if !sawOpenFocus {
		t.Fatalf("expected auto focus emulation on open_tab (tab 55), recorded=%#v", recorded)
	}
	if !sawClaimFocus {
		t.Fatalf("expected auto focus emulation on claim_tab (tab 77), recorded=%#v", recorded)
	}
	if !sawTimeout15000 {
		t.Fatalf("expected timeoutMs=15000 forwarded on executeCdp, recorded=%#v", recorded)
	}
	if !sawCloseTab {
		t.Fatalf("expected closeTab on current tab 77, recorded=%#v", recorded)
	}
}

func TestMCPToolCallInvokesBrowserSocket(t *testing.T) {
	socketDir, err := os.MkdirTemp("/tmp", "obu-mcp-test-")
	if err != nil {
		t.Fatal(err)
	}
	defer os.RemoveAll(socketDir)
	socketPath := filepath.Join(socketDir, "browser.sock")
	listener, err := net.Listen("unix", socketPath)
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()

	requests := make(chan map[string]any, 1)
	serverDone := make(chan error, 1)
	go func() {
		conn, err := listener.Accept()
		if err != nil {
			serverDone <- err
			return
		}
		defer conn.Close()

		var request map[string]any
		if err := wire.ReadJSON(conn, &request); err != nil {
			serverDone <- err
			return
		}
		requests <- request
		response := map[string]any{
			"jsonrpc": "2.0",
			"id":      request["id"],
			"result": []any{
				map[string]any{"id": 321, "title": "Example", "url": "https://example.com"},
			},
		}
		if err := wire.WriteJSON(conn, response); err != nil {
			serverDone <- err
			return
		}
		serverDone <- nil
	}()

	server := newMCPServer(socketOptions{socketPath: socketPath, timeout: time.Second})
	input := strings.Join([]string{
		`{"jsonrpc":"2.0","id":"init","method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"test","version":"0"}}}`,
		`{"jsonrpc":"2.0","method":"notifications/initialized"}`,
		`{"jsonrpc":"2.0","id":"call-1","method":"tools/call","params":{"name":"user_tabs","arguments":{}}}`,
		"",
	}, "\n")
	var output bytes.Buffer

	if err := server.serve(strings.NewReader(input), &output); err != nil {
		t.Fatal(err)
	}
	if err := <-serverDone; err != nil {
		t.Fatal(err)
	}
	browserRequest := <-requests
	if browserRequest["method"] != "getUserTabs" {
		t.Fatalf("expected getUserTabs browser request, got %#v", browserRequest["method"])
	}
	params, _ := browserRequest["params"].(map[string]any)
	if params["session_id"] == "" || params["turn_id"] == "" {
		t.Fatalf("expected MCP tool call to include session and turn ids, got %#v", params)
	}

	responses := decodeMCPResponses(t, output.Bytes())
	if len(responses) != 2 {
		t.Fatalf("expected initialize and tools/call responses, got %#v", responses)
	}
	callResult, _ := responses[1]["result"].(map[string]any)
	if callResult["isError"] != false {
		t.Fatalf("expected successful tool result, got %#v", callResult)
	}
	if _, ok := callResult["structuredContent"].(map[string]any); !ok {
		t.Fatalf("expected structuredContent with browser response, got %#v", callResult)
	}
	content, _ := callResult["content"].([]any)
	if len(content) != 1 {
		t.Fatalf("expected text content mirror, got %#v", callResult["content"])
	}
}

func decodeMCPResponses(t *testing.T, payload []byte) []map[string]any {
	t.Helper()
	lines := strings.Split(strings.TrimSpace(string(payload)), "\n")
	responses := make([]map[string]any, 0, len(lines))
	for _, line := range lines {
		if strings.TrimSpace(line) == "" {
			continue
		}
		var response map[string]any
		if err := json.Unmarshal([]byte(line), &response); err != nil {
			t.Fatalf("failed to decode MCP response %q: %v", line, err)
		}
		responses = append(responses, response)
	}
	return responses
}

// rpcFailure is an error that the browser answers with.
type rpcFailure string

// fakeBrowser listens on the returned socket and answers with reply. A nil answer drops the connection.
func fakeBrowser(t *testing.T, reply func(method string, tabID int, params map[string]any) any) string {
	t.Helper()
	socketDir, err := os.MkdirTemp("/tmp", "obu-mcp-par-")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { os.RemoveAll(socketDir) })
	listener, err := net.Listen("unix", filepath.Join(socketDir, "browser.sock"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { listener.Close() })
	go func() {
		for {
			conn, err := listener.Accept()
			if err != nil {
				return
			}
			go func() {
				defer conn.Close()
				var request map[string]any
				if wire.ReadJSON(conn, &request) != nil {
					return
				}
				method, _ := request["method"].(string)
				params, _ := request["params"].(map[string]any)
				target, _ := params["target"].(map[string]any)
				tabID, _ := numberAsInt(target["tabId"])
				if cdpMethod, ok := params["method"].(string); ok {
					method = cdpMethod
				}
				switch result := reply(method, tabID, params).(type) {
				case nil:
				case rpcFailure:
					_ = wire.WriteJSON(conn, map[string]any{"jsonrpc": "2.0", "id": request["id"], "error": map[string]any{"code": -32000, "message": string(result)}})
				default:
					_ = wire.WriteJSON(conn, map[string]any{"jsonrpc": "2.0", "id": request["id"], "result": result})
				}
			}()
		}
	}()
	return listener.Addr().String()
}

// serveMCPCalls runs calls against a fakeBrowser. It returns the text of each answer and the order of the answers.
func serveMCPCalls(t *testing.T, timeout time.Duration, reply func(method string, tabID int, params map[string]any) any, calls ...string) (map[string]string, []string) {
	t.Helper()
	var output bytes.Buffer
	server := newMCPServer(socketOptions{socketPath: fakeBrowser(t, reply), timeout: timeout})
	if err := server.serve(strings.NewReader(strings.Join(calls, "\n")), &output); err != nil {
		t.Fatal(err)
	}
	texts, order := map[string]string{}, []string{}
	for _, response := range decodeMCPResponses(t, output.Bytes()) {
		id, _ := response["id"].(string)
		result, _ := response["result"].(map[string]any)
		content, _ := result["content"].([]any)
		texts[id], _ = content[0].(map[string]any)["text"].(string)
		order = append(order, id)
	}
	return texts, order
}

func mcpCall(id string, tool string, arguments string, parallel bool) string {
	meta := ""
	if parallel {
		meta = `,"_meta":{"` + mcpParallelKey + `":true}`
	}
	return `{"jsonrpc":"2.0","id":"` + id + `","method":"tools/call","params":{"name":"` + tool + `","arguments":` + arguments + meta + `}}`
}

func TestMCPParallelCallsOverlapAndKeepCurrentTab(t *testing.T) {
	secondTab := make(chan struct{})
	var mu sync.Mutex
	var evaluated []int
	texts, order := serveMCPCalls(t, 5*time.Second, func(method string, tabID int, _ map[string]any) any {
		switch method {
		case "createTab":
			return map[string]any{"id": 55}
		case "Runtime.evaluate":
			if tabID == 1 {
				<-secondTab // answers only once the other tab was reached
			}
			mu.Lock()
			evaluated = append(evaluated, tabID)
			mu.Unlock()
			if tabID == 2 {
				close(secondTab)
			}
		}
		return map[string]any{"tab": tabID}
	},
		mcpCall("open", "open_tab", `{}`, false),
		mcpCall("one", "cdp", `{"tab_id":1,"method":"Runtime.evaluate"}`, true),
		mcpCall("two", "cdp", `{"tab_id":2,"method":"Runtime.evaluate"}`, true),
		mcpCall("current", "cdp", `{"method":"Runtime.evaluate"}`, false),
	)
	if want := []int{2, 1, 55}; !slices.Equal(evaluated, want) {
		t.Fatalf("expected tabs %v in this order, got %v", want, evaluated)
	}
	if order[0] != "open" || order[3] != "current" {
		t.Fatalf("expected unmarked calls to run alone, got %v", order)
	}
	for id, tab := range map[string]string{"one": `"tab":1}`, "two": `"tab":2}`, "current": `"tab":55}`} {
		if !strings.Contains(texts[id], tab) {
			t.Fatalf("expected %s to get its own answer, got %q", id, texts[id])
		}
	}
}

func TestMCPRunsOtherCallsOneAtATime(t *testing.T) {
	var running, most atomic.Int32
	_, order := serveMCPCalls(t, 5*time.Second, func(string, int, map[string]any) any {
		most.Store(max(most.Load(), running.Add(1)))
		time.Sleep(5 * time.Millisecond)
		running.Add(-1)
		return map[string]any{"id": 7}
	},
		mcpCall("a", "cdp", `{"tab_id":1,"method":"Runtime.evaluate"}`, false),
		mcpCall("b", "cdp", `{"tab_id":2,"method":"Runtime.evaluate"}`, false),
		mcpCall("c", "open_tab", `{}`, true), // changes the current tab, so the mark does not count
		mcpCall("d", "tabs", `{}`, true),
	)
	if most.Load() != 1 || !slices.Equal(order, []string{"a", "b", "c", "d"}) {
		t.Fatalf("expected one call at a time in order, got %d at once and %v", most.Load(), order)
	}
}

func TestMCPParallelWaitsShareTheirTimeouts(t *testing.T) {
	const timeout = time.Second
	start := time.Now()
	var lone atomic.Int64
	// Tab 1 never loads, tab 2 needs longer than one timeout, and tab 3 is ready at once.
	texts, order := serveMCPCalls(t, timeout, func(_ string, tabID int, _ map[string]any) any {
		state := "loading"
		if tabID == 3 || (tabID == 2 && time.Since(start) > timeout*3/2) {
			state = "complete"
		}
		if tabID == 4 {
			lone.CompareAndSwap(0, int64(time.Since(start)))
		}
		return map[string]any{"result": map[string]any{"value": state}}
	},
		mcpCall("stuck", "wait_load", `{"tab_id":1}`, true),
		mcpCall("slow", "wait_load", `{"tab_id":2}`, true),
		mcpCall("ready", "wait_load", `{"tab_id":3}`, true),
		mcpCall("lone", "wait_load", `{"tab_id":4}`, false),
	)
	if order[0] != "ready" || !strings.Contains(texts["ready"], "complete") {
		t.Fatalf("expected the ready tab to answer first, got %v %v", order, texts)
	}
	if !strings.Contains(texts["slow"], "complete") || !strings.Contains(texts["stuck"], "timed out waiting for load in tab 1") {
		t.Fatalf("expected only the stuck tab to time out, got %v", texts)
	}
	took := time.Since(start) - time.Duration(lone.Load())
	if !strings.Contains(texts["lone"], "timed out waiting for load in tab 4") || took < timeout || took > timeout*19/10 {
		t.Fatalf("expected a lone wait to end after one timeout, got %q after %v", texts["lone"], took)
	}
}

func TestWaitLoadGivesUpWhenOthersKeepTheTimeout(t *testing.T) {
	const timeout = 200 * time.Millisecond
	runner := newActionRunner(socketOptions{timeout: timeout, socketPath: fakeBrowser(t, func(string, int, map[string]any) any {
		return map[string]any{"result": map[string]any{"value": "loading"}}
	})})
	runner.loadTimeout.Lock() // as if other waits always took the next turn
	start := time.Now()
	done := make(chan error, 1)
	go func() {
		_, _, err := runner.runWaitLoadAction([]string{"--tab-id", "1"})
		done <- err
	}()
	select {
	case err := <-done:
		if err == nil || !strings.Contains(err.Error(), "timed out waiting for load in tab 1") || time.Since(start) < 6*timeout {
			t.Fatalf("expected a timeout after six turns, got %v after %v", err, time.Since(start))
		}
	case <-time.After(20 * timeout):
		t.Fatal("expected the wait to give up")
	}
}

func TestMCPLostBrowserFailsEveryParallelCall(t *testing.T) {
	var calls []string
	for _, id := range []string{"1", "2", "3", "4"} {
		calls = append(calls, mcpCall(id, "page_info", `{"tab_id":`+id+`}`, true))
	}
	texts, _ := serveMCPCalls(t, 5*time.Second, func(method string, _ int, _ map[string]any) any {
		if method == "attach" {
			return map[string]any{}
		}
		return nil
	}, append(calls, mcpCall("next", "tabs", `{}`, false))...)
	if len(texts) != 5 {
		t.Fatalf("expected an answer to every call, got %v", texts)
	}
	for id, text := range texts {
		if !strings.Contains(text, "the connection to the browser broke") {
			t.Fatalf("expected call %s to report the lost browser, got %q", id, text)
		}
	}
}

func TestMCPCommandsForAFrame(t *testing.T) {
	var targets []any
	frames := []any{map[string]any{"id": "f1", "url": "https://pay.example/"}}
	results, sent := callMCP(t, time.Second, func(method string, _ int, params map[string]any) any {
		switch method {
		case "getFrames":
			return frames
		case "Runtime.evaluate":
			targets = append(targets, params["target"])
			return map[string]any{"result": map[string]any{"value": map[string]any{"text": "page"}}}
		}
		return map[string]any{}
	},
		mcpCall("plain", "page_info", `{"tab_id":1}`, false),
		mcpCall("list", "page_info", `{"tab_id":1,"frames":true}`, false),
		mcpCall("frame", "cdp", `{"tab_id":1,"frame_id":"f1","method":"Runtime.evaluate"}`, false),
		mcpCall("plan", "run_action_plan", `{"script":"page-info --frames --tab-id 1\ncdp Runtime.evaluate --tab-id 1 --frame-id f1"}`, false),
		mcpCall("empty", "cdp", `{"tab_id":1,"frame_id":"","method":"Runtime.evaluate"}`, false),
		mcpCall("number", "cdp", `{"tab_id":1,"frame_id":7,"method":"Runtime.evaluate"}`, false),
		mcpCall("missing", "run_action_plan", `{"script":"cdp Runtime.evaluate --tab-id 1 --frame-id"}`, false),
	)
	if text := contentTexts(results["plain"])[0]; strings.Contains(text, "frames") {
		t.Fatalf("expected no frames without asking, got %s", text)
	}
	for _, id := range []string{"list", "plan"} {
		if text := contentTexts(results[id])[0]; !strings.Contains(text, `"value":{"frames":[{"id":"f1","url":"https://pay.example/"}],"text":"page"}`) {
			t.Fatalf("%s: expected the frames beside the text, got %s", id, text)
		}
	}
	for _, id := range []string{"empty", "number", "missing"} {
		if results[id]["isError"] != true {
			t.Fatalf("%s: a frame id that is no id must fail, got %#v", id, results[id])
		}
	}
	if text := contentTexts(results["empty"])[0]; !strings.Contains(text, "nothing was sent") || !strings.Contains(text, "Call page_info with frames: true again") {
		t.Fatalf("expected to hear what to do, got %s", text)
	}
	page, frame := map[string]any{"tabId": 1.0}, map[string]any{"tabId": 1.0, "frameId": "f1"}
	if want := []any{page, page, frame, page, frame}; !reflect.DeepEqual(targets, want) {
		t.Fatalf("expected the commands at %v, got %v (%v)", want, targets, sent)
	}
}
