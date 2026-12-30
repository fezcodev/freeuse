package main

import (
	"bytes"
	"encoding/json"
	"net"
	"os"
	"path/filepath"
	"strings"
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
