// The first input command to a tab turns on focus emulation, unless the client has set it itself.
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import vm from "node:vm";

const FOCUS = "Emulation.setFocusEmulationEnabled";
const MOVE = "Input.dispatchMouseEvent";
const KEY = "Input.dispatchKeyEvent";

async function setup() {
  const sent = [];
  const listener = () => ({ addListener() {} });
  let onDetach;
  const chrome = {
    alarms: { create: async () => {}, onAlarm: listener() },
    debugger: {
      attach: async () => {},
      onDetach: { addListener: (callback) => (onDetach = callback) },
      onEvent: listener(),
      sendCommand: async (_target, method, params) => (sent.push([method, params?.enabled]), {})
    },
    downloads: { onChanged: listener(), onCreated: listener() },
    runtime: {
      connectNative: () => ({ onDisconnect: listener(), onMessage: listener(), postMessage() {} }),
      onInstalled: listener(),
      onMessage: listener()
    },
    storage: { local: { get: async () => ({}), set: async () => {} } },
    tabs: { query: async () => [{ id: 1, windowId: 7 }], sendMessage: async () => ({ ok: true }) }
  };
  const context = vm.createContext({ chrome, clearTimeout() {}, console, crypto, setTimeout: () => 1 });
  const source = await readFile(new URL("background.js", import.meta.url), "utf8");
  vm.runInContext(`${source}\nglobalThis.backend = backend;`, context);
  const { backend } = context;
  const ids = { session_id: "s", turn_id: "t" };
  (await backend.store.getSession("s")).chromeGroupId = 3;
  const attach = () => backend.attach({ ...ids, tabId: 1 });
  await attach();
  return {
    attach,
    cdp: (method, commandParams) => backend.executeCdp({ ...ids, method, commandParams, target: { tabId: 1 } }),
    detach: () => onDetach({ tabId: 1 }),
    sent
  };
}

test("focus comes once, before the first input, and again after a detach", async () => {
  const { attach, cdp, detach, sent } = await setup();
  await cdp("Runtime.evaluate");
  await cdp(MOVE);
  await cdp(KEY);
  assert.deepEqual(sent, [["Runtime.evaluate", undefined], [FOCUS, true], [MOVE, undefined], [KEY, undefined]]);
  detach();
  await attach();
  await cdp(KEY);
  assert.deepEqual(sent.slice(-2), [[FOCUS, true], [KEY, undefined]]);
});

test("a client that turned it off keeps it off", async () => {
  const { cdp, sent } = await setup();
  await cdp(FOCUS, { enabled: false });
  await cdp(MOVE);
  assert.deepEqual(sent, [[FOCUS, false], [MOVE, undefined]]);
});
