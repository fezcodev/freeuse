package main

import (
	"fmt"
	"os/exec"
	"strings"
	"testing"
)

func TestWaitArguments(t *testing.T) {
	w, err := parseWait("wait_for_change", map[string]any{"selector": "#panel", "tab_id": 7, "since": "a"})
	if err != nil || w.State != "changed" || w.TimeoutMS != 2000 {
		t.Fatal(w, err)
	}
	for _, bad := range []any{
		nil, "#panel", map[string]any{}, map[string]any{"selector": " "},
		map[string]any{"selector": 1}, map[string]any{"selector": "x", "tab_id": 8},
		map[string]any{"selector": "x", "state": "unknown"}, map[string]any{"selector": "x", "text": "value"},
		map[string]any{"selector": "x", "state": "visible", "text": false},
		map[string]any{"selector": "x", "timeout_ms": 0}, map[string]any{"selector": "x", "timeout_ms": 7501},
		map[string]any{"selector": "x", "timeout_ms": 1.5}, map[string]any{"selector": "x", "timeoutMS": 2},
	} {
		if _, err := parseWait("act", map[string]any{"wait_for": bad}); err == nil {
			t.Fatalf("accepted %v", bad)
		}
	}
	if _, err := parseWait("act", map[string]any{"wait_for": map[string]any{"selector": "x"}, "settle_ms": 0}); err == nil {
		t.Fatal("accepted conflicting wait modes")
	}
}

func TestWaitInPage(t *testing.T) {
	if _, err := exec.LookPath("node"); err != nil {
		t.Skip("node not installed")
	}
	const mock = `
const assert = require('node:assert/strict');
globalThis.location = new URL('https://example.org');
globalThis.window = globalThis.top = globalThis;
let active, clicks=0, visible=true;
class MutationObserver {
  constructor(callback) { this.callback=callback; }
  observe() { assert.equal(active,undefined); active=this; }
  disconnect() { active=undefined; }
}
const panel = {innerText:'Pending',checkVisibility:()=>visible,getClientRects:()=>[{}]};
let nodes = [panel];
const document = {querySelectorAll(selector) {
  if (selector === '[') throw new SyntaxError();
  assert.equal(selector, '#panel'); return nodes.slice();
}};
const opts = {selector:'#panel', state:'changed', timeout_ms:250};
const action=['snapshot','ref','click',''];
globalThis.__freeuseControls = {snapshot:'snapshot', perform(...args) {
  assert.deepEqual(args,action.slice(1)); clicks++;
  assert.ok(active); queueMicrotask(()=>active.callback([{target:{parentNode:panel}}])); return 'done';
}};
(async()=>{
  assert.equal((await wait({...opts,selector:'['},action)).status,'invalid_selector');
  assert.equal((await wait(opts,['old'])).status,'stale');
  assert.equal(clicks,0); assert.equal(active,undefined);
  assert.equal((await wait(opts,action)).status,'matched');
  assert.equal(clicks,1); assert.equal(active,undefined);
  const changed=wait(opts);
  active.callback([{target:{}}]); assert.ok(active);
  nodes=[{...panel}]; active.callback([{target:document}]);
  assert.equal((await changed).status,'matched');
  const later=wait({...opts,state:'visible',text:'Ready'});
  assert.ok(active); setTimeout(()=>{nodes[0].innerText='Ready!';active.callback([])},5);
  assert.equal((await later).status,'matched');
  visible=false; assert.equal((await wait({...opts,state:'hidden'})).status,'matched');
  visible=true; assert.equal((await wait({...opts,state:'visible'})).status,'matched');
  const out=await wait({...opts,timeout_ms:15});
  assert.equal(out.status,'timeout'); assert.ok(out.elapsed_ms>=0);
  assert.equal(active,undefined); assert.equal(clicks,1);
  assert.deepEqual(Object.keys(out).sort(),['elapsed_ms','status']);
})().catch(e=>{ console.error(e); process.exitCode=1; });`
	cmd := exec.Command("node", "--input-type=commonjs")
	cmd.Stdin = strings.NewReader(fmt.Sprintf("const wait = %s;\n%s", waitForChange, mock))
	if output, err := cmd.CombinedOutput(); err != nil {
		t.Fatalf("%v: %s", err, output)
	}
}
