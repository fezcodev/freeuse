package main

import (
	"bytes"
	"strings"
	"sync"
	"testing"
	"time"
)

// callMCP returns the whole result of each call, by id, and the methods that reached the browser.
func callMCP(t *testing.T, timeout time.Duration, reply func(method string, tabID int, params map[string]any) any, calls ...string) (map[string]map[string]any, []string) {
	t.Helper()
	var mu sync.Mutex
	var sent []string
	socket := fakeBrowser(t, func(method string, tabID int, params map[string]any) any {
		mu.Lock()
		sent = append(sent, method)
		mu.Unlock()
		return reply(method, tabID, params)
	})
	var output bytes.Buffer
	if err := newMCPServer(socketOptions{socketPath: socket, timeout: timeout}).serve(strings.NewReader(strings.Join(calls, "\n")), &output); err != nil {
		t.Fatal(err)
	}
	results := map[string]map[string]any{}
	for _, response := range decodeMCPResponses(t, output.Bytes()) {
		id, _ := response["id"].(string)
		results[id], _ = response["result"].(map[string]any)
	}
	mu.Lock()
	defer mu.Unlock()
	return results, sent
}

func contentTexts(result map[string]any) []string {
	var texts []string
	content, _ := result["content"].([]any)
	for _, item := range content {
		text, _ := item.(map[string]any)["text"].(string)
		texts = append(texts, text)
	}
	return texts
}

func TestMCPFailedCallsSaySo(t *testing.T) {
	const slow = 300 * time.Millisecond
	const gone = "Tab 1 is not part of browser session s"
	evaluate := `{"tab_id":1,"method":"Runtime.evaluate"}`
	for _, test := range []struct {
		name, tool, arguments string
		at                    string // the browser method that answers; all others succeed
		answer                any
		text                  string
		detail                string
	}{
		{"timeout in the browser", "cdp", evaluate, "Runtime.evaluate", rpcFailure("Timed out after 500ms waiting for CDP command."),
			"cdp Runtime.evaluate failed: Timed out after 500ms waiting for CDP command. " + mayHaveHappened,
			`{"error":{"code":-32000,"message":"Timed out after 500ms waiting for CDP command."},"id":"cli-1","jsonrpc":"2.0"}`},
		{"no answer", "cdp", evaluate, "Runtime.evaluate", slow,
			"cdp Runtime.evaluate failed: timed out after 100ms without an answer from the browser. " + mayHaveHappened, "i/o timeout"},
		{"no answer before the command was sent", "cdp", evaluate, "attach", slow,
			"cdp Runtime.evaluate failed: timed out after 100ms without an answer from the browser.", "i/o timeout"},
		{"no answer to a call that only reads", "page_info", `{"tab_id":1}`, "Runtime.evaluate", slow,
			"page_info failed: timed out after 100ms without an answer from the browser.", "i/o timeout"},
		{"lost connection", "cdp", evaluate, "Runtime.evaluate", nil,
			"cdp Runtime.evaluate failed: the connection to the browser broke before it answered. " + mayHaveHappened, "EOF"},
		{"closed tab", "navigate", `{"tab_id":1,"url":"https://a.example/"}`, "attach", rpcFailure(gone),
			"navigate failed: " + gone + ". It is closed, or this session did not open or claim it. The tabs tool lists the tabs you can use.", gone},
		{"error of the debugger", "cdp", evaluate, "Runtime.evaluate", rpcFailure(`{"code":-32602,"data":"expression missing","message":"Invalid parameters"}`),
			"cdp Runtime.evaluate failed: Invalid parameters: expression missing.", `"message":"{\"code\":-32602`},
		{"page that goes away", "cdp", evaluate, "Runtime.evaluate", rpcFailure(`{"code":-32000,"message":"Inspected target navigated or closed"}`),
			"cdp Runtime.evaluate failed: Inspected target navigated or closed. " + mayHaveHappened, "navigated or closed"},
		{"page that can't be loaded", "navigate", `{"tab_id":1,"url":"https://a.example/"}`, "Page.navigate", map[string]any{"errorText": "net::ERR_NAME_NOT_RESOLVED"},
			"navigate failed: the browser did not load the page: net::ERR_NAME_NOT_RESOLVED.", `"errorText":"net::ERR_NAME_NOT_RESOLVED"`},
		{"page that can't be loaded, through cdp", "cdp", `{"tab_id":1,"method":"Page.navigate"}`, "Page.navigate", map[string]any{"errorText": "net::ERR_ABORTED", "isDownload": false},
			"cdp Page.navigate failed: the browser did not load the page: net::ERR_ABORTED. The tab may still show the page from before.", "ERR_ABORTED"},
		{"navigation without an answer", "navigate", `{"tab_id":1,"url":"https://a.example/"}`, "Page.navigate", rpcFailure("Timed out after 10000ms waiting for CDP command."),
			"navigate failed: Timed out after 10000ms waiting for CDP command. The page may still load, so check with wait_load or page_info before you navigate again.", "Timed out"},
		{"page that breaks page_info", "page_info", `{"tab_id":1}`, "Runtime.evaluate", map[string]any{"exceptionDetails": map[string]any{"text": "Uncaught"}},
			"page_info failed: the page's own code broke the reading of it. Try cdp with Runtime.evaluate.", "exceptionDetails"},
		{"wait for a page that never loads", "wait_load", `{"tab_id":1}`, "Runtime.evaluate", map[string]any{"result": map[string]any{"value": "interactive"}},
			`wait_load failed: timed out waiting for load in tab 1. Its readyState is "interactive". The page may be usable all the same: check with page_info.`, ""},
		{"any other tool", "finalize_tabs", `{}`, "finalizeTabs", rpcFailure("finalizeTabs cannot keep unknown tab 1"),
			"finalize_tabs failed: finalizeTabs cannot keep unknown tab 1.", "unknown tab 1"},
	} {
		t.Run(test.name, func(t *testing.T) {
			results, _ := callMCP(t, 100*time.Millisecond, func(method string, _ int, _ map[string]any) any {
				if method != test.at {
					return map[string]any{}
				}
				if wait, ok := test.answer.(time.Duration); ok {
					time.Sleep(wait)
					return nil
				}
				return test.answer
			}, mcpCall("call", test.tool, test.arguments, false))
			result := results["call"]
			texts := contentTexts(result)
			if result["isError"] != true || texts[0] != test.text {
				t.Fatalf("expected a failed call with %q, got %#v", test.text, result)
			}
			if test.detail == "" {
				if len(texts) != 1 {
					t.Fatalf("expected only the sentence, got %q", texts)
				}
			} else if len(texts) != 2 || !strings.Contains(texts[1], test.detail) {
				t.Fatalf("expected the details %q, got %q", test.detail, texts)
			}
			if strings.HasPrefix(test.detail, "{") && (texts[1] != test.detail || result["structuredContent"].(map[string]any)["error"] == nil) {
				t.Fatalf("expected the browser's own answer unchanged, got %#v", result)
			}
		})
	}
}

func TestMCPAnswersThatAreNoFailure(t *testing.T) {
	for name, result := range map[string]string{
		"JavaScript that throws": `{"exceptionDetails":{"text":"Uncaught"},"result":{"type":"object"}}`,
		"a download":             `{"errorText":"net::ERR_ABORTED","isDownload":true}`,
	} {
		method, answer := "Runtime.evaluate", map[string]any{"exceptionDetails": map[string]any{"text": "Uncaught"}, "result": map[string]any{"type": "object"}}
		if name == "a download" {
			method, answer = "Page.navigate", map[string]any{"errorText": "net::ERR_ABORTED", "isDownload": true}
		}
		results, _ := callMCP(t, time.Second, func(string, int, map[string]any) any { return answer },
			mcpCall("call", "cdp", `{"tab_id":1,"method":"`+method+`"}`, false),
			mcpCall("plan", "run_action_plan", `{"script":"cdp --tab-id 1 `+method+`\nping"}`, false))
		texts := contentTexts(results["call"])
		if results["call"]["isError"] != false || len(texts) != 1 || texts[0] != `{"id":"cli-1","jsonrpc":"2.0","result":`+result+`}` {
			t.Fatalf("%s: expected the plain answer, got %#v", name, results["call"])
		}
		if results["plan"]["isError"] != false || !strings.Contains(contentTexts(results["plan"])[0], `"action":"ping"`) {
			t.Fatalf("%s: expected the plan to go on, got %#v", name, results["plan"])
		}
	}
}

func TestMCPBrowserThatIsNotConnected(t *testing.T) {
	var output bytes.Buffer
	server := newMCPServer(socketOptions{socketPath: t.TempDir() + "/none.sock", timeout: time.Second})
	if err := server.serve(strings.NewReader(mcpCall("call", "open_tab", `{}`, false)), &output); err != nil {
		t.Fatal(err)
	}
	result, _ := decodeMCPResponses(t, output.Bytes())[0]["result"].(map[string]any)
	if texts := contentTexts(result); result["isError"] != true || !strings.HasPrefix(texts[0], "open_tab failed: the browser is not connected, so nothing was sent.") {
		t.Fatalf("expected to hear that nothing was sent, got %#v", result)
	}
}

func TestMCPOpenTabKeepsTheTabWhoseLoadingFailed(t *testing.T) {
	for name, answer := range map[string]any{
		"net::ERR_CONNECTION_REFUSED":    map[string]any{"errorText": "net::ERR_CONNECTION_REFUSED"},
		"Cannot navigate to invalid URL": rpcFailure("Cannot navigate to invalid URL"),
		"connection to the browser":      nil,
	} {
		results, _ := callMCP(t, time.Second, func(method string, tabID int, _ map[string]any) any {
			switch method {
			case "createTab":
				return map[string]any{"id": 55}
			case "Page.navigate":
				return answer
			}
			return map[string]any{"tab": tabID}
		}, mcpCall("open", "open_tab", `{"url":"https://a.example/"}`, false), mcpCall("next", "cdp", `{"method":"Runtime.evaluate"}`, false))
		open := results["open"]
		if text := contentTexts(open)[0]; open["isError"] != true || !strings.Contains(text, name) || !strings.Contains(text, "Tab 55 is open and is the current tab") {
			t.Fatalf("expected a failure that names the open tab, got %#v", open)
		}
		result, _ := open["structuredContent"].(map[string]any)["result"].(map[string]any)
		navigate, _ := result["navigate"].(map[string]any)
		if id, _ := numberAsInt(result["tab"].(map[string]any)["id"]); id != 55 || navigate["errorText"] == nil {
			t.Fatalf("expected the tab and the error in the result, got %#v", result)
		}
		if !strings.Contains(contentTexts(results["next"])[0], `"tab":55`) {
			t.Fatalf("expected the next call to reach the new tab, got %#v", results["next"])
		}
	}
}

func TestMCPFailedClaimLeavesNoCurrentTab(t *testing.T) {
	results, sent := callMCP(t, time.Second, func(method string, _ int, _ map[string]any) any {
		switch method {
		case "createTab":
			return map[string]any{"id": 55}
		case "claimUserTab":
			return rpcFailure("No tab with id: 77.")
		}
		return map[string]any{}
	},
		mcpCall("open", "open_tab", `{}`, false),
		mcpCall("claim", "claim_tab", `{"tab_id":77}`, false),
		mcpCall("click", "cdp", `{"method":"Input.dispatchMouseEvent"}`, false))
	if results["claim"]["isError"] != true || results["click"]["isError"] != true || strings.Contains(strings.Join(sent, " "), "Input.") {
		t.Fatalf("expected the click to stay away from the tab before, got %#v after %v", results, sent)
	}
}

func TestMCPActionPlanStopsAtTheLineThatFails(t *testing.T) {
	results, sent := callMCP(t, time.Second, func(method string, _ int, _ map[string]any) any {
		if method == "Page.nope" {
			return rpcFailure("'Page.nope' wasn't found")
		}
		return map[string]any{"ok": true}
	}, mcpCall("plan", "run_action_plan", `{"script":"ping\ncdp --tab-id 1 Page.nope\nturn-ended"}`, false))
	plan := results["plan"]
	if want := "run_action_plan failed: line 2 (cdp): 'Page.nope' wasn't found. All lines before it ran, and none after it."; plan["isError"] != true || contentTexts(plan)[0] != want {
		t.Fatalf("expected %q, got %#v", want, plan)
	}
	result, _ := plan["structuredContent"].(map[string]any)["result"].(map[string]any)
	steps, _ := result["steps"].([]any)
	if len(steps) != 2 || steps[1].(map[string]any)["response"].(map[string]any)["error"] == nil {
		t.Fatalf("expected the step that ran and the one that failed, got %#v", steps)
	}
	if strings.Contains(strings.Join(sent, " "), "turnEnded") {
		t.Fatalf("expected nothing after the failure, got %v", sent)
	}
}

func TestWaitLoadEndsWithItsTabButNotWithAPassingError(t *testing.T) {
	const timeout = 3 * time.Second
	start := time.Now()
	asked := 0
	results, _ := callMCP(t, timeout, func(method string, tabID int, _ map[string]any) any {
		if method != "Runtime.evaluate" {
			return map[string]any{}
		}
		if tabID == 1 {
			return rpcFailure("Tab 1 is not part of browser session s")
		}
		if asked++; asked == 1 {
			return rpcFailure(`{"code":-32000,"message":"Inspected target navigated or closed"}`)
		}
		return map[string]any{"result": map[string]any{"value": "complete"}}
	}, mcpCall("closed", "wait_load", `{"tab_id":1}`, false), mcpCall("changes", "wait_load", `{"tab_id":2}`, false))
	if results["closed"]["isError"] != true || results["changes"]["isError"] != false || time.Since(start) >= timeout {
		t.Fatalf("expected only the closed tab to fail, and at once, got %#v after %v", results, time.Since(start))
	}
}
