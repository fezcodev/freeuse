// Commands that wait for a frame keep a background tab drawing, and only for as long as they need it.
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import vm from "node:vm";

const START = "Page.startScreencast";
const STOP = "Page.stopScreencast";
const MOVE = "Input.dispatchMouseEvent";
const SHOT = "Page.captureScreenshot";

async function setup({ active = false, focused = false, platform = "X11; Linux x86_64" } = {}) {
  const sent = [];
  const timers = new Map();
  const listener = () => ({ addListener() {} });
  let onDetach;
  let reply = async () => ({});
  const chrome = {
    alarms: { create: async () => {}, onAlarm: listener() },
    debugger: {
      attach: async () => {},
      onDetach: { addListener: (callback) => (onDetach = callback) },
      onEvent: listener(),
      sendCommand: (_target, method, params) => {
        sent.push([method, params]);
        return method === START || method === STOP ? Promise.resolve({}) : reply(method);
      }
    },
    downloads: { onChanged: listener(), onCreated: listener() },
    runtime: {
      connectNative: () => ({ onDisconnect: listener(), onMessage: listener(), postMessage() {} }),
      onInstalled: listener(),
      onMessage: listener()
    },
    storage: { local: { get: async () => ({}), set: async () => {} } },
    tabs: { query: async () => [{ active, id: 1, windowId: 7 }], sendMessage: async () => ({ ok: true }) },
    windows: { get: async () => ({ focused }) }
  };
  let nextTimer = 1;
  const context = vm.createContext({
    chrome,
    clearTimeout: (id) => timers.delete(id),
    console,
    crypto,
    navigator: { userAgent: `Mozilla/5.0 (${platform})` },
    setTimeout: (callback, ms) => (timers.set(nextTimer, { callback, ms }), nextTimer++)
  });
  const source = await readFile(new URL("background.js", import.meta.url), "utf8");
  vm.runInContext(`${source}\nglobalThis.backend = backend;`, context);
  const { backend } = context;
  const ids = { session_id: "s", turn_id: "t" };
  (await backend.store.getSession("s")).chromeGroupId = 3;
  await backend.attach({ ...ids, tabId: 1 });
  // Focus has its own tests, in input-focus.test.mjs.
  await backend.executeCdp({ ...ids, method: "Emulation.setFocusEmulationEnabled", target: { tabId: 1 } });
  sent.length = 0;
  return {
    cdp: (method, extra) => backend.executeCdp({ ...ids, method, target: { tabId: 1 }, ...extra }),
    detach: () => onDetach({ tabId: 1 }),
    fire: (ms) => {
      for (const [id, timer] of [...timers]) if (timer.ms === ms) (timers.delete(id), timer.callback());
    },
    methods: () => sent.map(([method]) => method),
    setReply: (next) => (reply = next),
    timers
  };
}

test("one hold covers a burst of commands and ends after a pause", async () => {
  const { cdp, fire, methods } = await setup();
  await cdp(MOVE);
  await cdp(SHOT);
  assert.deepEqual(methods(), [START, MOVE, SHOT]);
  fire(500);
  assert.equal(methods().at(-1), STOP);
  await cdp(MOVE);
  assert.deepEqual(methods().slice(-2), [START, MOVE]);
});

test("a tab in front of the focused window and other commands need no hold", async () => {
  const front = await setup({ active: true, focused: true });
  await front.cdp(MOVE);
  assert.deepEqual(front.methods(), [MOVE]);
  const behind = await setup({ active: true, focused: false });
  await behind.cdp("Runtime.evaluate");
  await behind.cdp(MOVE);
  assert.deepEqual(behind.methods(), ["Runtime.evaluate", START, MOVE]);
});

test("on macOS nothing is held", async () => {
  const { cdp, methods } = await setup({ platform: "Macintosh; Intel Mac OS X 10_15_7" });
  await cdp(MOVE);
  await cdp(SHOT);
  assert.deepEqual(methods(), [MOVE, SHOT]);
});

test("a command that never answers does not keep the tab drawing", async () => {
  const { cdp, fire, methods, setReply } = await setup();
  setReply(() => new Promise(() => {}));
  const stuck = cdp(SHOT, { timeoutMs: 1234 });
  const rejected = assert.rejects(stuck, /Timed out after 1234ms/);
  await new Promise(setImmediate);
  fire(500);
  assert.equal(methods().includes(STOP), false);
  fire(1234);
  await rejected;
  fire(500);
  assert.equal(methods().at(-1), STOP);
});

test("a client's own screencast is left alone", async () => {
  const { cdp, methods, timers } = await setup();
  await cdp(MOVE);
  await cdp(START);
  await cdp(MOVE);
  assert.deepEqual(methods(), [START, MOVE, STOP, START, MOVE]);
  assert.equal([...timers.values()].some(({ ms }) => ms === 500), false);
  await cdp(STOP);
  await cdp(MOVE);
  assert.deepEqual(methods().slice(-3), [STOP, START, MOVE]);
});

test("detaching forgets the hold", async () => {
  const { cdp, detach, methods, timers } = await setup();
  await cdp(MOVE);
  detach();
  assert.equal([...timers.values()].some(({ ms }) => ms === 500), false);
  assert.equal(methods().includes(STOP), false);
});
