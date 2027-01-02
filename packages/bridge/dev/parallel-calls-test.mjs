// Which browser calls may overlap, and the order of all others.
import test from "node:test";
import assert from "node:assert/strict";
import { normalizeConfig } from "../src/config.mjs";
import { MAX_PARALLEL, McpChild, PARALLEL } from "../src/engines/mcp-child.mjs";
import { obuChild, ocuChild, tabKeys } from "../src/engines/native.mjs";
import { readPolicyFromConfig } from "../src/live-policy.mjs";
import { Session, textResult } from "../src/session.mjs";

const settle = () => new Promise(setImmediate);
const evaluate = (tab_id) => ["cdp", { tab_id, method: "Runtime.evaluate" }];

// Records what the engine was sent; finish(label) answers a call.
function engine(make = () => obuChild({}, "test", "s")) {
  const c = make();
  const sent = [], open = new Map(), done = [];
  c.request = (_, params) => new Promise((resolve, reject) => {
    const label = params.arguments.label;
    sent.push(label);
    open.set(label, { resolve, reject, params });
  });
  const call = (label, name, args = {}) => {
    const p = c.call(name, { ...args, label });
    p.then(() => done.push(label), () => done.push(label));
    return p;
  };
  const finish = async (label, error) => {
    const o = open.get(label);
    open.delete(label);
    if (error) o.reject(error); else o.resolve(label);
    await settle();
  };
  return { c, sent, open, done, call, finish };
}

test("different tabs overlap, and one tab keeps its order", async () => {
  const { call, sent, finish, open } = engine();
  call("a1", "navigate", { tab_id: 1, url: "https://a.example/" });
  call("a2", "wait_load", { tab_id: 1 });
  call("a3", "page_info", { tab_id: 1 });
  call("b1", ...evaluate(2));
  call("b2", ...evaluate(2));
  assert.deepEqual(sent, ["a1", "b1"]);
  assert.equal(open.get("a1").params._meta[PARALLEL], true);
  await finish("b1");
  assert.deepEqual(sent, ["a1", "b1", "b2"]);
  await finish("a1");
  await finish("a2");
  assert.deepEqual(sent, ["a1", "b1", "b2", "a2", "a3"]);
});

test("calls to an iframe keep their order with the calls to its tab", async () => {
  const { call, sent, finish } = engine();
  call("a1", "cdp", { tab_id: 1, frame_id: "f", method: "Runtime.evaluate" });
  call("a2", ...evaluate(1));
  call("a3", "page_info", { tab_id: 1, frames: true });
  call("a4", "cdp", { tab_id: 1, frame_id: "g", method: "Input.dispatchMouseEvent" });
  call("b1", ...evaluate(2));
  assert.deepEqual(sent, ["a1", "b1"]);
  for (const label of ["a1", "a2", "a3"]) await finish(label);
  assert.deepEqual(sent, ["a1", "b1", "a2", "a3", "a4"]);
});

test("every other call waits for all before it and holds back all after it", async () => {
  const alone = [
    ["open_tab"], ["claim_tab", { tab_id: 9 }], ["close_tab", { tab_id: 9 }], ["finalize_tabs"], ["turn_ended"], ["tabs"],
    ["run_action_plan", { script: "page-info" }], ["call", { method: "getTabs" }], ["move_mouse", { tab_id: 9, x: 1, y: 1 }],
    // Without a usable tab_id the engine takes the current tab or refuses.
    ["page_info"], ["page_info", { tab_id: null }], ["navigate", { tab_id: "9", url: "https://a.example/" }], ["cdp", { method: "Runtime.evaluate" }],
    // These reach beyond the named tab.
    ["cdp", { tab_id: 9 }], ["cdp", { tab_id: 9, method: "Page.bringToFront" }], ["cdp", { tab_id: 9, method: "Target.closeTarget" }],
    ["cdp", { tab_id: 9, method: "Browser.close" }], ["cdp", { tab_id: 9, method: "Storage.clearCookies" }], ["cdp", { tab_id: 9, method: "Network.setCookie" }],
  ];
  for (const [name, args] of alone) {
    const { call, sent, finish, open } = engine();
    call("a", ...evaluate(1));
    call("b", ...evaluate(2));
    call("x", name, args);
    call("c", ...evaluate(3));
    await finish("a");
    assert.deepEqual(sent, ["a", "b"], name);
    await finish("b");
    assert.deepEqual(sent, ["a", "b", "x"], name);
    assert.equal(open.get("x").params._meta, undefined, name);
    await finish("x");
    assert.deepEqual(sent, ["a", "b", "x", "c"], name);
  }
});

test("a limit holds for all calls, for one site and for one URL", async () => {
  const many = engine();
  for (let i = 0; i < MAX_PARALLEL + 2; i++) many.call(i, ...evaluate(i));
  assert.equal(many.sent.length, MAX_PARALLEL);
  await many.finish(3);
  assert.deepEqual(many.sent.at(-1), MAX_PARALLEL);

  const site = engine();
  for (let i = 0; i < 5; i++) site.call(i, "navigate", { tab_id: i, url: `https://a.example/${i}` });
  site.call("other", "navigate", { tab_id: 8, url: "https://b.example/" });
  assert.deepEqual(site.sent, [0, 1, 2, "other"]);
  await site.finish(1);
  assert.deepEqual(site.sent, [0, 1, 2, "other", 3]);

  const url = engine();
  url.call("one", "navigate", { tab_id: 1, url: "https://a.example" });
  url.call("two", "cdp", { tab_id: 2, method: "Page.navigate", params: { url: "https://a.example/#part" } });
  url.call("read", ...evaluate(3));
  assert.deepEqual(url.sent, ["one", "read"]);
  await url.finish("one");
  assert.deepEqual(url.sent, ["one", "read", "two"]);
  assert.deepEqual(tabKeys("navigate", { tab_id: 1, url: "not a url" }), { "tab 1": 1 });
});

test("a call that fails or times out frees its tab", async () => {
  const { c, call, sent, finish } = engine();
  const failed = call("a1", ...evaluate(1));
  call("a2", ...evaluate(1));
  await finish("a1", new Error("boom"));
  await assert.rejects(failed, /boom/);
  assert.deepEqual(sent, ["a1", "a2"]);

  delete c.request; // the real one, to an engine that never answers
  c.send = (m) => sent.push(m.params.arguments.label);
  const late = c.call("page_info", { tab_id: 5, label: "b1" }, 20);
  const next = c.call("page_info", { tab_id: 5, label: "b2" }, 20);
  await assert.rejects(late, /timed out/);
  await assert.rejects(next, /timed out/);
  assert.deepEqual(sent, ["a1", "a2", "b1", "b2"]);
});

test("an engine that dies fails every call, sent or waiting", async () => {
  const c = new McpChild({ name: "fake", command: process.execPath, args: ["-e", `
    require("node:readline").createInterface({ input: process.stdin }).on("line", (l) => {
      const m = JSON.parse(l);
      if (m.method === "tools/call") return setTimeout(() => process.exit(3), 50);
      if (m.id) console.log(JSON.stringify({ jsonrpc: "2.0", id: m.id, result: { tools: [] } }));
    });`], keysFor: tabKeys });
  await c.start();
  const calls = [1, 2, 3, 3].map((tab) => c.call(...evaluate(tab)));
  calls.push(c.call("tabs", {}), c.call(...evaluate(4)));
  const results = await Promise.allSettled(calls);
  assert.deepEqual(results.map((r) => r.status), Array(6).fill("rejected"));
  for (const r of results.slice(0, 3)) assert.match(r.reason.message, /exited \(3\)/);
  for (const r of results.slice(3)) assert.match(r.reason.message, /not running/);
});

test("app control still runs one call at a time", async () => {
  const { call, sent, finish, open } = engine(() => ocuChild({}, "test"));
  call("a", "click", { app: "x", tab_id: 1 });
  call("b", "page_info", { tab_id: 2 });
  assert.deepEqual(sent, ["a"]);
  assert.equal(open.get("a").params._meta, undefined);
  await finish("a");
  assert.deepEqual(sent, ["a", "b"]);
});

test("a pause stops the calls that still wait; a turn ends after the last running call", async (t) => {
  const source = { apps: { engine: "open-computer-use", allow: ["com.example.One"] }, tabs: { engine: "open-browser-use" } };
  const cfg = normalizeConfig(source, { appsSupported: true });
  cfg.readPolicy = () => readPolicyFromConfig(source, { appsSupported: true });
  const browser = engine(), ended = [];
  const s = new Session(cfg, "t", { start: async (kind) => {
    const c = kind === "tabs" ? browser.c : ocuChild(cfg, "t");
    c.tools = (kind === "tabs" ? ["page_info"] : ["click"]).map((name) => ({ name, inputSchema: { properties: { app: {} } } }));
    if (kind === "apps") Object.assign(c, { request: async () => textResult("ok"), notify: (m) => ended.push(m) });
    return c;
  } });
  t.after(() => s.close());
  await s.listTools();
  await s.callTool("click", { app: "com.example.One" });
  const read = (label, tab_id) => s.callTool("page_info", { tab_id, label });
  const [a, b, waiting] = [read("a", 1), read("b", 2), read("a2", 1)];
  await settle();
  assert.deepEqual(browser.sent, ["a", "b"]);
  source.tabsPaused = true;
  s.turnEnded("client");
  await browser.finish("a");
  assert.equal(await a, "a");
  assert.match((await waiting).content[0].text, /paused/);
  assert.deepEqual([browser.sent, ended], [["a", "b"], []]);
  await browser.finish("b");
  assert.equal(await b, "b");
  assert.deepEqual(ended, ["notifications/turn-ended"]);
});
