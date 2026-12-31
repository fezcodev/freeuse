// Focus emulation that FreeUse switched on goes off while a tab is idle, and comes back before the next command.
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import vm from "node:vm";

const FOCUS = "Emulation.setFocusEmulationEnabled";
const MOVE = "Input.dispatchMouseEvent";
const EVAL = "Runtime.evaluate";
const MINUTE = 60_000;

// A browser whose extension worker can be started again. The debugger and storage.session outlive the worker.
function setup() {
  const sent = [];
  const stored = {};
  const area = (data) => ({ get: async () => ({ ...data }), set: async (values) => void Object.assign(data, values) });
  const local = area({});
  const session = area(stored);
  const ids = { session_id: "s", turn_id: "t" };
  let now = 1_000_000;
  const start = async () => {
    const alarms = [];
    let onDetach;
    const listener = (add = () => {}) => ({ addListener: add });
    const chrome = {
      alarms: { create: async () => {}, onAlarm: listener((run) => alarms.push(run)) },
      debugger: {
        attach: async () => {},
        detach: async () => {},
        onDetach: listener((run) => (onDetach = run)),
        onEvent: listener(),
        sendCommand: async ({ tabId }, method, params) => (sent.push([tabId, method, params?.enabled]), {})
      },
      downloads: { onChanged: listener(), onCreated: listener() },
      runtime: {
        connectNative: () => {
          throw new Error("no host");
        },
        onInstalled: listener(),
        onMessage: listener()
      },
      storage: { local, session },
      tabs: { query: async () => [{ id: 1, windowId: 7 }, { id: 2, windowId: 7 }], sendMessage: async () => ({ ok: true }) }
    };
    const context = vm.createContext({
      chrome,
      clearTimeout() {},
      console,
      crypto,
      Date: class extends Date {
        static now = () => now;
      },
      setTimeout: () => 1
    });
    const source = await readFile(new URL("background.js", import.meta.url), "utf8");
    vm.runInContext(`${source}\nglobalThis.backend = backend;`, context);
    const { backend } = context;
    (await backend.store.getSession("s")).chromeGroupId = 3;
    for (const tabId of [1, 2]) await backend.attach({ ...ids, tabId });
    return {
      backend,
      cdp: (method, commandParams, extra) =>
        backend.executeCdp({ ...ids, method, commandParams, target: { tabId: 1 }, ...extra }),
      detach: () => backend.detach({ ...ids, tabId: 1 }),
      onDetach: () => onDetach({ tabId: 1 }),
      wait: (minutes) => {
        now += minutes * MINUTE;
        for (const run of alarms) run({ name: "open-browser-use-heartbeat" });
      }
    };
  };
  return { ids, sent, start, take: () => sent.splice(0).map(([, ...rest]) => rest) };
}

const automatic = { automatic: true };

test("an idle tab is released once, and the next command switches focus on first", async () => {
  const { start, take } = setup();
  const { cdp, wait } = await start();
  await cdp(FOCUS, { enabled: true }, automatic);
  wait(4);
  await cdp(EVAL);
  wait(4);
  assert.deepEqual(take(), [[FOCUS, true], [EVAL, undefined]]);
  wait(1);
  wait(5);
  assert.deepEqual(take(), [[FOCUS, false]]);
  await Promise.all([cdp(MOVE), cdp(EVAL)]);
  assert.deepEqual(take(), [[FOCUS, true], [MOVE, undefined], [EVAL, undefined]]);
  wait(5);
  assert.deepEqual(take(), [[FOCUS, false]]);
});

test("focus from the first input is released too, tab by tab", async () => {
  const { sent, start } = setup();
  const { cdp, wait } = await start();
  await cdp(MOVE);
  wait(3);
  await cdp(MOVE, undefined, { target: { tabId: 2 } });
  sent.length = 0;
  wait(3);
  assert.deepEqual(sent, [[1, FOCUS, false]]);
});

test("a client that switches focus on itself keeps the tab awake, also over a worker restart", async () => {
  const { start, take } = setup();
  const { cdp, wait } = await start();
  await cdp(FOCUS, { enabled: true }, automatic);
  await cdp(FOCUS, { enabled: true });
  await cdp(FOCUS, { enabled: true }, automatic);
  take();
  wait(60);
  (await start()).wait(60);
  assert.deepEqual(take(), []);
});

test("a restarted worker releases the tab that the last one left focused, and wakes one that was released", async () => {
  const { start, take } = setup();
  const first = await start();
  await first.cdp(FOCUS, { enabled: true }, automatic);
  take();
  const second = await start();
  second.wait(4);
  assert.deepEqual(take(), []);
  second.wait(1);
  assert.deepEqual(take(), [[FOCUS, false]]);
  const third = await start();
  await third.cdp(EVAL);
  assert.deepEqual(take(), [[FOCUS, true], [EVAL, undefined]]);
});

for (const how of ["detach", "onDetach"]) {
  test(`nothing is sent to a tab after ${how}`, async () => {
    const { start, take } = setup();
    const tab = await start();
    await tab.cdp(FOCUS, { enabled: true }, automatic);
    await tab[how]();
    await new Promise(setImmediate);
    take();
    tab.wait(10);
    (await start()).wait(10);
    assert.deepEqual(take(), []);
  });
}
