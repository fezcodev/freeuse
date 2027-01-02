// Iframes of other sites: which ones an agent sees, and that a command reaches exactly the document it was meant for.
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import vm from "node:vm";

const AUTO = "Target.setAutoAttach";
const TREE = "Page.getFrameTree";
const EVALUATE = "Runtime.evaluate";

// kids: session of the parent ("" is the page itself) -> [[session, url, type]]. A document's id is "doc-" and its session.
async function setup(kids = { "": [["one", "https://pay.example/form"]] }) {
  const sent = [];
  const events = new Set();
  const documents = new Map(Object.values(kids).flat().map(([session, url]) => [session, { loaderId: `doc-${session}`, url }]));
  const listener = () => ({ addListener() {} });
  let onDetach;
  const timers = [];
  const chrome = {
    alarms: { create: async () => {}, onAlarm: listener() },
    debugger: {
      attach: async () => {},
      getTargets: async () => [],
      onDetach: { addListener: (callback) => (onDetach = callback) },
      onEvent: { addListener: (callback) => events.add(callback), removeListener: (callback) => events.delete(callback) },
      sendCommand: async ({ tabId, sessionId = "", ...rest }, method, params) => {
        assert.deepEqual(Object.keys(rest), []);
        sent.push([tabId, sessionId, method, params]);
        const frame = documents.get(sessionId);
        if (sessionId && !frame) throw new Error("Session with given id not found.");
        if (method === TREE) return { frameTree: { frame: await frame } };
        if (method === AUTO && params.autoAttach) {
          for (const [session, url, type = "iframe"] of kids[sessionId] ?? []) {
            for (const callback of events) {
              callback({ tabId, ...(sessionId && { sessionId }) }, "Target.attachedToTarget", { sessionId: session, targetInfo: { type, url } });
            }
          }
        }
        return {};
      }
    },
    downloads: { onChanged: listener(), onCreated: listener() },
    runtime: {
      connectNative: () => ({ onDisconnect: listener(), onMessage: listener(), postMessage() {} }),
      onInstalled: listener(),
      onMessage: listener()
    },
    storage: { local: { get: async () => ({}), set: async () => {} } },
    tabs: { query: async () => [{ id: 1, windowId: 7 }, { id: 2, windowId: 7 }], sendMessage: async () => ({ ok: true }) }
  };
  const context = vm.createContext({ chrome, clearTimeout() {}, console, crypto, setTimeout: (callback, ms) => timers.push({ callback, ms }) });
  const source = await readFile(new URL("background.js", import.meta.url), "utf8");
  vm.runInContext(`${source}\nglobalThis.backend = backend;`, context);
  const { backend } = context;
  const ids = { session_id: "s", turn_id: "t" };
  (await backend.store.getSession("s")).chromeGroupId = 3;
  for (const tabId of [1, 2]) await backend.attach({ ...ids, tabId });
  return {
    backend,
    cdp: (frameId, method = EVALUATE, target = {}) =>
      backend.executeCdp({ ...ids, method, target: { tabId: 1, ...(frameId !== undefined && { frameId }), ...target } }),
    detach: (tabId) => onDetach({ tabId }),
    documents,
    frames: async (tabId = 1) => JSON.parse(JSON.stringify(await backend.getFrames({ ...ids, tabId }))),
    reached: (method = EVALUATE) => sent.filter((command) => command[2] === method).map(([tabId, sessionId]) => [tabId, sessionId]),
    sent,
    timeOut: (ms) => timers.filter((timer) => timer.ms === ms).forEach((timer) => timer.callback())
  };
}

test("nothing attaches to a frame until an agent asks", async () => {
  const { cdp, frames, reached, sent } = await setup();
  await cdp();
  assert.deepEqual(reached(AUTO), []);
  assert.deepEqual(await frames(), [{ id: "doc-one", url: "https://pay.example/form" }]);
  const attached = sent.filter(([, , method, params]) => method === AUTO && params.autoAttach);
  assert.equal(attached.every(([, , , { filter, waitForDebuggerOnStart }]) => filter.length === 1 && filter[0].type === "iframe" && !waitForDebuggerOnStart), true);
});

test("the list has nested web frames, and no workers, extensions or browser pages", async () => {
  const { cdp, frames, reached } = await setup({
    "": [
      ["ad", `https://ad.example/${"x".repeat(900)}`],
      ["worker", "https://pay.example/sw.js", "service_worker"],
      ["extension", "chrome-extension://abc/panel.html"],
      ["refused", "chrome-error://chromewebdata/"],
      ["sandbox", "about:srcdoc"]
    ],
    ad: [["inner", "https://inner.example/"]],
    extension: [["hidden", "https://hidden.example/"]]
  });
  const list = await frames();
  assert.deepEqual(list.map(({ id }) => id), ["doc-ad", "doc-inner", "doc-sandbox"]);
  assert.equal(list[0].url.length, 201);
  await cdp("doc-inner");
  assert.deepEqual(reached(), [[1, "inner"]]);
  for (const id of ["doc-worker", "doc-extension", "doc-refused", "doc-hidden"]) {
    await assert.rejects(cdp(id), /has no frame/);
  }
  assert.equal(reached().length, 1);
});

test("a frame that loaded again or is gone gets nothing, and neither does the page", async () => {
  const { cdp, documents, frames, reached } = await setup();
  await assert.rejects(cdp("doc-one"), /Tab 1 has no frame doc-one now.* Nothing was sent\. Call page_info with frames: true/);
  await frames();
  documents.get("one").loaderId = "doc-new";
  await assert.rejects(cdp("doc-one"), /has no frame doc-one/);
  assert.deepEqual((await frames()).map(({ id }) => id), ["doc-new"]);
  await cdp("doc-new");
  documents.delete("one");
  await assert.rejects(cdp("doc-new"), /has no frame doc-new/);
  assert.deepEqual(reached(), [[1, "one"]]);
});

test("a frame belongs to its tab, until the debugger lets go of it", async () => {
  const { backend, cdp, detach, frames, reached } = await setup();
  await frames();
  await assert.rejects(cdp("doc-one", EVALUATE, { tabId: 2 }), /Tab 2 has no frame/);
  await assert.rejects(cdp("doc-one", EVALUATE, { tabId: 3 }), /is not part of browser session/);
  await assert.rejects(cdp("doc-one", EVALUATE, { tabId: undefined }), /its id and its tab/);
  detach(1);
  assert.equal(backend.iframesByTabId.size, 0);
  assert.deepEqual(reached(), []);
});

test("commands for the whole tab and raw sessions do not work through a frame", async () => {
  const { cdp, frames, reached, sent } = await setup();
  await frames();
  const before = sent.length;
  for (const method of ["Target.attachToTarget", "Target.getTargets", "Emulation.setFocusEmulationEnabled", "Page.startScreencast"]) {
    await assert.rejects(cdp("doc-one", method), /is for the whole tab/);
  }
  for (const id of [5, null, ""]) await assert.rejects(cdp(id));
  assert.equal(sent.length, before);
  await cdp(undefined, EVALUATE, { sessionId: "one" });
  assert.deepEqual(reached(), [[1, ""]]);
});

test("a frame that hangs neither holds up the list nor runs a command after its timeout", async () => {
  const { cdp, documents, frames, reached, timeOut } = await setup({ "": [["one", "https://a.example/"], ["two", "https://b.example/"]] });
  await frames();
  const document = documents.get("one");
  let answer;
  documents.set("one", new Promise((resolve) => (answer = resolve)));
  const late = assert.rejects(cdp("doc-one"), /Timed out/);
  await new Promise(setImmediate);
  const list = frames();
  await new Promise(setImmediate);
  timeOut(2_000);
  const [hung, two] = await list;
  assert.deepEqual([hung.id, hung.url, two.id], [undefined, "https://a.example/", "doc-two"]);
  assert.match(hung.error, /did not answer/);
  timeOut(10_000);
  await late;
  answer(document);
  await new Promise(setImmediate);
  assert.deepEqual(reached(), []);
});

test("once frames are listed, the page draws before the first mouse command after anything else", async () => {
  const { backend, cdp, frames, sent } = await setup();
  const mouse = "Input.dispatchMouseEvent";
  const send = async (type) => {
    sent.length = 0;
    await backend.executeCdp({ session_id: "s", turn_id: "t", method: mouse, commandParams: { type }, target: { tabId: 1 } });
    return sent.filter(([, , method]) => method === mouse || method === EVALUATE).map(([, , method, params]) => (/requestAnimationFrame/.test(params?.expression) ? "draw" : method));
  };
  assert.deepEqual(await send("mousePressed"), [mouse]);
  await frames();
  assert.deepEqual(await send("mousePressed"), ["draw", mouse]);
  assert.deepEqual(await send("mouseReleased"), [mouse]);
  await cdp("doc-one"); // may scroll the page, as any other command
  assert.deepEqual(await send("mouseWheel"), ["draw", mouse]);
  assert.deepEqual(await send("mousePressed"), ["draw", mouse]);
});
