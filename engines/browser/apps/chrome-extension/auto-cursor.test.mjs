// Node test for automatic cursor animation on CDP input commands.
// Run: node apps/chrome-extension/auto-cursor.test.mjs

import { readFile } from "node:fs/promises";
import { fileURLToPath } from "node:url";
import path from "node:path";
import vm from "node:vm";
import assert from "node:assert/strict";

const HERE = path.dirname(fileURLToPath(import.meta.url));
const BG_PATH = path.join(HERE, "background.js");

function createChromeFake() {
  const state = {
    nextTabId: 2000,
    nextGroupId: 200,
    tabs: new Map(),
    groups: new Map(),
    attached: new Set(),
    storage: {},
    sentMessages: [],
    cdpCommands: []
  };

  const chrome = {
    storage: {
      local: {
        async get(key) {
          if (typeof key === "string") {
            return key in state.storage ? { [key]: state.storage[key] } : {};
          }
          return { ...state.storage };
        },
        async set(obj) {
          Object.assign(state.storage, obj);
        }
      }
    },
    windows: {
      async getAll() {
        return [{ id: 1, type: "normal", focused: true }];
      }
    },
    tabs: {
      async create({ url }) {
        const id = state.nextTabId++;
        const tab = { id, windowId: 1, groupId: -1, url: url ?? "about:blank", active: false };
        state.tabs.set(id, tab);
        return { ...tab };
      },
      async get(tabId) {
        const tab = state.tabs.get(tabId);
        if (!tab) throw new Error(`No tab ${tabId}`);
        return { ...tab };
      },
      async query(filter) {
        const out = [];
        for (const tab of state.tabs.values()) {
          if (filter && typeof filter.groupId === "number" && tab.groupId !== filter.groupId) continue;
          out.push({ ...tab });
        }
        return out;
      },
      async group({ tabIds, groupId }) {
        const gid = typeof groupId === "number" ? groupId : state.nextGroupId++;
        if (!state.groups.has(gid)) state.groups.set(gid, { id: gid, windowId: 1, title: "" });
        const ids = Array.isArray(tabIds) ? tabIds : [tabIds];
        for (const id of ids) {
          const tab = state.tabs.get(id);
          if (tab) tab.groupId = gid;
        }
        return gid;
      },
      async ungroup(tabIds) {
        const ids = Array.isArray(tabIds) ? tabIds : [tabIds];
        for (const id of ids) {
          const tab = state.tabs.get(id);
          if (tab) tab.groupId = -1;
        }
      },
      async remove(tabIds) {
        const ids = Array.isArray(tabIds) ? tabIds : [tabIds];
        for (const id of ids) {
          state.tabs.delete(id);
          state.attached.delete(id);
        }
      },
      async sendMessage(tabId, message) {
        state.sentMessages.push({ tabId, message });
        return { ok: true };
      },
      onRemoved: { addListener() {} }
    },
    tabGroups: {
      async get(groupId) {
        const g = state.groups.get(groupId);
        if (!g) throw new Error(`No group ${groupId}`);
        return { ...g };
      },
      async update(groupId, props) {
        const g = state.groups.get(groupId);
        if (g) Object.assign(g, props);
      },
      async query() {
        return [...state.groups.values()];
      },
      onRemoved: { addListener() {} }
    },
    scripting: {
      async executeScript() {
        return [];
      },
      async registerContentScripts() {},
      async unregisterContentScripts() {}
    },
    debugger: {
      async attach({ tabId }) {
        state.attached.add(tabId);
      },
      async detach({ tabId }) {
        state.attached.delete(tabId);
      },
      async sendCommand(target, method, commandParams) {
        state.cdpCommands.push({ target, method, commandParams });
        return { ok: true };
      },
      onDetach: { addListener() {} },
      onEvent: { addListener() {} }
    },
    downloads: {
      onCreated: { addListener() {} },
      onChanged: { addListener() {} },
      onDeterminingFilename: { addListener() {} }
    },
    runtime: {
      id: "test-ext-id",
      getManifest: () => ({ version: "0.1.0" }),
      connectNative: () => ({
        onMessage: { addListener() {} },
        onDisconnect: { addListener() {} },
        postMessage() {}
      }),
      onMessage: { addListener() {} },
      onStartup: { addListener() {} },
      onInstalled: { addListener() {} }
    },
    alarms: {
      async create() {},
      async clear() {},
      onAlarm: { addListener() {} }
    }
  };

  return { chrome, state };
}

async function loadBackend(chrome) {
  const source = await readFile(BG_PATH, "utf8");
  const wrapped = `${source}\n;globalThis.__testBackend = backend;\n`;
  const context = vm.createContext({
    chrome,
    console,
    crypto,
    setTimeout,
    clearTimeout,
    URL,
    Date,
    Math,
    Map,
    Set,
    Promise
  });
  vm.runInContext(wrapped, context, { filename: BG_PATH });
  return context.__testBackend;
}

async function flushMicrotasks() {
  for (let i = 0; i < 6; i++) {
    await new Promise((resolve) => setTimeout(resolve, 5));
  }
}

async function run() {
  const { chrome, state } = createChromeFake();
  const backend = await loadBackend(chrome);
  const session_id = "sess-auto-cursor";
  const turn_id = "turn-1";

  const created = await backend.createTab({ session_id, turn_id, url: "https://example.com" });
  const tabId = created.id;
  await backend.attach({ session_id, turn_id, tabId });
  state.sentMessages.length = 0;

  // 1. mouseMoved animates once and throttles rapid burst within 80ms
  await backend.executeCdp({
    session_id,
    turn_id,
    target: { tabId },
    method: "Input.dispatchMouseEvent",
    commandParams: { type: "mouseMoved", x: 100, y: 150 }
  });
  await backend.executeCdp({
    session_id,
    turn_id,
    target: { tabId },
    method: "Input.dispatchMouseEvent",
    commandParams: { type: "mouseMoved", x: 110, y: 160 }
  });
  // 2. mousePressed bypasses move throttle and sets click: true, but throttles rapid bursts within 40ms
  await backend.executeCdp({
    session_id,
    turn_id,
    target: { tabId },
    method: "Input.dispatchMouseEvent",
    commandParams: { type: "mousePressed", x: 220, y: 330, button: "left", clickCount: 1 }
  });
  await backend.executeCdp({
    session_id,
    turn_id,
    target: { tabId },
    method: "Input.dispatchMouseEvent",
    commandParams: { type: "mousePressed", x: 240, y: 350, button: "left", clickCount: 1 }
  });
  // 3. mouseReleased and (0,0) are ignored
  await backend.executeCdp({
    session_id,
    turn_id,
    target: { tabId },
    method: "Input.dispatchMouseEvent",
    commandParams: { type: "mouseReleased", x: 220, y: 330, button: "left", clickCount: 1 }
  });
  await backend.executeCdp({
    session_id,
    turn_id,
    target: { tabId },
    method: "Input.dispatchMouseEvent",
    commandParams: { type: "mousePressed", x: 0, y: 0, button: "left", clickCount: 1 }
  });
  // 4. keyDown triggers focus glide once (throttled within 250ms)
  await backend.executeCdp({
    session_id,
    turn_id,
    target: { tabId },
    method: "Input.dispatchKeyEvent",
    commandParams: { type: "keyDown", text: "a" }
  });
  await backend.executeCdp({
    session_id,
    turn_id,
    target: { tabId },
    method: "Input.dispatchKeyEvent",
    commandParams: { type: "keyDown", text: "b" }
  });

  await flushMicrotasks();

  const cursorMoves = state.sentMessages.filter((m) => m.message?.type === "OPEN_BROWSER_USE_CURSOR");
  assert.equal(cursorMoves.length, 2, `expected 2 cursor moves (burst click throttled), got ${cursorMoves.length}`);
  assert.equal(cursorMoves[0].message.x, 100);
  assert.equal(cursorMoves[0].message.y, 150);
  assert.equal(cursorMoves[0].message.click, false);
  assert.equal(cursorMoves[1].message.x, 220);
  assert.equal(cursorMoves[1].message.y, 330);
  assert.equal(cursorMoves[1].message.click, true);

  const focusMsgs = state.sentMessages.filter((m) => m.message?.type === "OPEN_BROWSER_USE_CURSOR_FOCUS");
  assert.equal(focusMsgs.length, 1, `expected 1 focus message, got ${focusMsgs.length}`);

  // 5. After 45ms, another mousePressed succeeds
  await new Promise((resolve) => setTimeout(resolve, 45));
  await backend.executeCdp({
    session_id,
    turn_id,
    target: { tabId },
    method: "Input.dispatchMouseEvent",
    commandParams: { type: "mousePressed", x: 300, y: 400, button: "left", clickCount: 1 }
  });
  await flushMicrotasks();
  const cursorMovesAfter = state.sentMessages.filter((m) => m.message?.type === "OPEN_BROWSER_USE_CURSOR");
  assert.equal(cursorMovesAfter.length, 3, `expected 3 cursor moves after 45ms, got ${cursorMovesAfter.length}`);
  assert.equal(cursorMovesAfter[2].message.click, true);

  // 6. Page.captureScreenshot hides cursor before capture and restores after (including on error)
  const timeline = [];
  const origSendMsg = chrome.tabs.sendMessage;
  const origSendCmd = chrome.debugger.sendCommand;
  chrome.tabs.sendMessage = async (id, msg) => {
    if (msg?.type === "OPEN_BROWSER_USE_CURSOR_CAPTURE_HIDDEN") {
      timeline.push(`hide:${msg.hidden}`);
    }
    return await origSendMsg(id, msg);
  };
  let failNextScreenshot = false;
  chrome.debugger.sendCommand = async (target, method, commandParams) => {
    if (method === "Page.captureScreenshot") {
      timeline.push("cdp:screenshot");
      if (failNextScreenshot) throw new Error("capture failed");
    }
    return await origSendCmd(target, method, commandParams);
  };

  await backend.executeCdp({
    session_id,
    turn_id,
    target: { tabId },
    method: "Page.captureScreenshot",
    commandParams: { format: "png" }
  });
  assert.deepEqual(timeline, ["hide:true", "cdp:screenshot", "hide:false"]);

  timeline.length = 0;
  failNextScreenshot = true;
  await assert.rejects(() =>
    backend.executeCdp({
      session_id,
      turn_id,
      target: { tabId },
      method: "Page.captureScreenshot",
      commandParams: { format: "png" }
    })
  );
  assert.deepEqual(timeline, ["hide:true", "cdp:screenshot", "hide:false"]);

  chrome.tabs.sendMessage = origSendMsg;
  chrome.debugger.sendCommand = origSendCmd;

  // 7. finalizeTabs with handoff hides the cursor overlay cleanly
  state.sentMessages.length = 0;
  await backend.finalizeTabs({
    session_id,
    turn_id,
    keep: [{ tabId, status: "handoff" }]
  });
  await flushMicrotasks();
  const handoffStates = state.sentMessages.filter(
    (m) => m.tabId === tabId && m.message?.type === "OPEN_BROWSER_USE_CURSOR_STATE"
  );
  assert.ok(handoffStates.length >= 1, "expected cursor state hide message on handoff tab");
  assert.equal(handoffStates[handoffStates.length - 1].message.state.isVisible, false);

  console.log("auto-cursor.test.mjs: all assertions passed");
}

run().catch((err) => {
  console.error(err);
  process.exit(1);
});
