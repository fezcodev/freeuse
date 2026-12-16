package main

import (
	"encoding/json"
	"fmt"
	"net"
	"os/exec"
	"path/filepath"
	"reflect"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/ifuryst/open-browser-use/internal/wire"
)

func TestObservationDiff(t *testing.T) {
	before := &observation{id: "a", Elements: []control{{Ref: "1"}, {Ref: "2"}, {Ref: "3"}}}
	after := &observation{id: "b", Elements: []control{{Ref: "3"}, {Ref: "2", Checked: "true"}, {Ref: "4"}}}
	for _, since := range []string{"", "wrong"} {
		out := after.result(1, since, before)
		if out["diff"] != nil || !reflect.DeepEqual(out["elements"], after.Elements) {
			t.Fatalf("missing full snapshot: %v", out)
		}
	}
	out := after.result(1, "a", before)
	want := map[string]any{"since": "a", "added": []control{{Ref: "4"}}, "changed": []control{{Ref: "2", Checked: "true"}}, "removed": []string{"1"}}
	if out["elements"] != nil || !reflect.DeepEqual(out["diff"], want) {
		t.Fatal(out)
	}
}

func TestObservationRejectsInvalidAction(t *testing.T) {
	last := &observation{Elements: []control{{Ref: "ok", Ops: []string{"click", "fill"}}}}
	for _, args := range []map[string]any{
		{"ref": "old", "op": "click"}, {"ref": "ok", "op": "fill"}, {"ref": "ok", "op": "click", "value": "a"},
		{"ref": "ok", "op": "select", "value": "a"}, {"ref": "ok", "op": "eval"},
		{"ref": "ok", "op": "click", "settle_ms": 1501}, {"ref": "ok", "op": "click", "settle_ms": -1},
		{"ref": "ok", "op": "click", "settle_ms": 0.1},
	} {
		if _, err := parseControlAction(args, last); err == nil {
			t.Fatalf("accepted %v", args)
		}
	}
}

// Exercise the actual MCP and native JSON-RPC envelopes on a private socket.
func TestObservationRoundTrip(t *testing.T) {
	path := filepath.Join(t.TempDir(), "mock.sock")
	listener, err := net.Listen("unix", path)
	if err != nil {
		t.Fatal(err)
	}
	var requests atomic.Int32
	done := make(chan struct{})
	t.Cleanup(func() { listener.Close(); <-done })
	const text = `x'); throw 1; //`
	go func() {
		defer close(done)
		focused, dispatched, settled := false, false, false
		for {
			conn, err := listener.Accept()
			if err != nil {
				return
			}
			var request struct {
				ID     string
				Method string
				Params map[string]any
			}
			if err := wire.ReadJSON(conn, &request); err != nil {
				t.Error(err)
				conn.Close()
				return
			}
			requests.Add(1)
			p := request.Params
			if p["session_id"] != "test" || p["turn_id"] == nil {
				t.Error("missing session")
			}
			var result any = map[string]any{}
			switch request.Method {
			case "getTabs":
				result = []any{map[string]any{"id": 7, "url": "https://example.org"}}
			case "attach":
				if p["tabId"] != float64(7) {
					t.Error("attached unowned tab")
				}
			case "executeCdp":
				if !reflect.DeepEqual(p["target"], map[string]any{"tabId": float64(7)}) {
					t.Error("wrong target")
				}
				params := p["commandParams"].(map[string]any)
				switch p["method"] {
				case "Page.getFrameTree":
					result = map[string]any{"frameTree": map[string]any{"frame": map[string]any{"id": "main"}}}
				case "Page.createIsolatedWorld":
					if params["frameId"] != "main" || params["worldName"] == nil {
						t.Error("wrong world")
					}
					result = map[string]any{"executionContextId": 42}
				case "Emulation.setFocusEmulationEnabled":
					focused = params["enabled"] == true
				case "Runtime.callFunctionOn":
					if params["executionContextId"] != float64(42) {
						t.Error("wrong context")
					}
					var value any
					switch params["functionDeclaration"] {
					case observeControls:
						ref := "first"
						if dispatched && settled {
							ref = "second"
						}
						value = map[string]any{"url": "https://example.org", "elements": []control{{Ref: ref, Ops: []string{"fill"}}}}
					case performControl:
						args := params["arguments"].([]any)
						if !focused || args[3].(map[string]any)["value"] != text {
							t.Error("input not guarded or not literal")
						}
						dispatched = true
						value = "done"
					case waitForChange:
						args := params["arguments"].([]any)
						w := args[0].(map[string]any)["value"].(map[string]any)
						if w["selector"] != "#status" || params["awaitPromise"] != true {
							t.Error("invalid watch")
						}
						value = map[string]any{"status": "timeout", "elapsed_ms": 100}
						if a := args[1].(map[string]any)["value"]; a != nil {
							if !focused || !reflect.DeepEqual(a.([]any)[1:], []any{"second", "fill", text}) {
								t.Error("unexpected watched action")
							}
							value = map[string]any{"status": "matched", "elapsed_ms": 10}
						}
					case waitForDOMQuiet:
						if !dispatched || p["timeoutMs"].(float64) > 400 {
							t.Error("bad settle order/budget")
						}
						settled = true
						value = false
					default:
						t.Error("unexpected script")
					}
					result = map[string]any{"result": map[string]any{"value": value}}
				default:
					t.Errorf("unexpected CDP: %v", p["method"])
				}
			default:
				t.Errorf("unexpected RPC: %v", request.Method)
			}
			err = wire.WriteJSON(conn, map[string]any{"jsonrpc": "2.0", "id": request.ID, "result": result})
			conn.Close()
			if err != nil {
				t.Error(err)
				return
			}
		}
	}()
	s := newMCPServer(socketOptions{socketPath: path, timeout: time.Second, sessionID: "test"})
	s.runner.currentTabID = 7
	if _, err := s.runTool("observe", map[string]any{"tab_id": 8}); err == nil {
		t.Fatal("accepted unowned tab")
	}
	out, err := s.callTool(json.RawMessage(`{"name":"observe"}`))
	if err != nil || out["isError"] != false {
		t.Fatal(out, err)
	}
	first := out["structuredContent"].(map[string]any)["snapshot_id"]
	args := map[string]any{"op": "fill", "value": text, "ref": "first", "tab_id": 8}
	if _, err := s.runTool("act", args); err != errStaleRef {
		t.Fatalf("cross-tab: %v", err)
	}
	args["tab_id"] = 7
	params, _ := json.Marshal(map[string]any{"name": "act", "arguments": args})
	out, err = s.callTool(params)
	if err != nil || out["isError"] != false {
		t.Fatal(out, err)
	}
	fresh := out["structuredContent"].(map[string]any)
	if fresh["snapshot_id"] == first || fresh["settled"] != false || fresh["elements"].([]control)[0].Ref != "second" {
		t.Fatal(fresh)
	}
	if _, err := s.runTool("act", args); err != errStaleRef {
		t.Fatalf("old ref: %v", err)
	}
	watch := map[string]any{"selector": "#status", "timeout_ms": 100}
	result, err := s.runTool("wait_for_change", watch)
	if err != nil || !reflect.DeepEqual(result, map[string]any{"tab_id": 7, "wait": &waitResult{Status: "timeout", ElapsedMS: 100}}) {
		t.Fatal(result, err)
	}
	args["ref"], args["wait_for"], args["since"] = "second", watch, fresh["snapshot_id"]
	requests.Store(0)
	result, err = s.runTool("act", args)
	if err != nil {
		t.Fatal(err)
	}
	updated := result.(map[string]any)
	if updated["wait"].(*waitResult).Status != "matched" || updated["diff"] == nil || updated["elements"] != nil {
		t.Fatal(updated)
	}
	if calls := requests.Swap(0); calls != 5 {
		t.Fatalf("watched act: %d browser RPCs, expected 5", calls)
	}
	watch["since"] = updated["snapshot_id"]
	result, err = s.runTool("wait_for_change", watch)
	if err != nil || result.(map[string]any)["diff"] == nil {
		t.Fatal(result, err)
	}
	if calls := requests.Load(); calls != 6 {
		t.Fatalf("wait with diff: %d browser RPCs, expected 6", calls)
	}
}

func TestObservationIsolatedScripts(t *testing.T) {
	if _, err := exec.LookPath("node"); err != nil {
		t.Skip("node not installed")
	}
	mock := `
const assert = require('node:assert/strict');
globalThis.location = new URL('https://example.org/?private');
globalThis.window = globalThis.top = globalThis;
class HTMLElement {
  localName = 'button'; isConnected = true; innerText = 'Save'; ownerDocument = document;
  matches(s) { return s !== ':disabled' }
  closest() { return null } getAttribute() { return null } checkVisibility() { return true }
  scrollIntoView() {} getBoundingClientRect() { return {left:0,top:0,width:1,height:1} }
  contains(x) { return x === this } click() { clicks++ }
}
globalThis.document = {querySelectorAll:()=>[button], elementFromPoint:()=>button};
let button = new HTMLElement(), clicks = 0;
const ref = observe('a','').elements[0].ref;
assert.equal(observe('b','a').elements[0].ref, ref);
assert.equal(act('a',ref,'click'), 'stale');
assert.equal(act('b',ref,'click'), 'done');
button.innerText = 'Delete';
assert.equal(act('b',ref,'click'), 'stale');
button.innerText = 'Save'; button.isConnected = false; button = new HTMLElement();
assert.equal(act('b',ref,'click'), 'stale');
assert.notEqual(observe('c','b').elements[0].ref, ref);
button.localName = 'input'; button.type = 'password';
assert.equal(observe('d','c').elements.length, 0);
button.type = 'file'; assert.equal(observe('e','d').elements.length, 0);
button.type = 'text'; button.value = '';
button.focus = () => { document.activeElement = button };
const events = []; button.dispatchEvent = e => events.push(e.type);
const input = observe('f','e').elements[0];
assert.equal(act('f',input.ref,'fill','coffee'), 'done');
assert.equal(button.value,'coffee'); assert.deepEqual(events,['input','change']);
const filled = observe('g','f').elements[0];
assert.equal(filled.filled,true); assert(!JSON.stringify(filled).includes('coffee'));
button.localName = 'select'; button.options = [{value:'tea', matches:()=>false}];
const select = observe('h','g').elements[0];
assert.equal(act('h',select.ref,'select','unknown'), 'option');
assert.equal(act('h',select.ref,'select','tea'), 'done');
assert.equal(observe('i','h').elements[0].selected,'tea');
assert.equal(clicks, 1);`
	cmd := exec.Command("node", "--input-type=commonjs")
	cmd.Stdin = strings.NewReader(fmt.Sprintf("const observe = %s, act = %s, settle = %s;\n%s", observeControls, performControl, waitForDOMQuiet, mock))
	if output, err := cmd.CombinedOutput(); err != nil {
		t.Fatalf("%v: %s", err, output)
	}
}
