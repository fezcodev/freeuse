// Node tests for tab lifecycle reliability:
// - claimUserTab reclaims orphaned/dead-session tabs and finalized handoff tabs
// - claimUserTab still refuses tabs actively controlled by another live session
// - closeTab detaches and closes a single tab without affecting sibling tabs

import { readFile } from "node:fs/promises";
import { fileURLToPath } from "node:url";
import path from "node:path";
import vm from "node:vm";
import assert from "node:assert/strict";

const HERE = path.dirname(fileURLToPath(import.meta.url));
const BG_PATH = path.join(HERE, "background.js");

function createChromeFake(sharedStorage = {}) {
  const state = {
    nextTabId: 3000,
    nextGroupId: 300,
    tabs: new Map(),
    groups: new Map(),
    attached: new Set(),
    storage: sharedStorage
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
      async sendMessage() {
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
      async sendCommand() {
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

async function run() {
  const sharedStorage = {};
  const { chrome, state } = createChromeFake(sharedStorage);
  const backend = await loadBackend(chrome);

  // 1. Active session tab cannot be stolen by another session
  const tabA = await backend.createTab({ session_id: "sess-a", turn_id: "t1" });
  await backend.attach({ session_id: "sess-a", turn_id: "t1", tabId: tabA.id });
  await assert.rejects(
    () => backend.claimUserTab({ session_id: "sess-b", turn_id: "t1", tabId: tabA.id }),
    /already part of browser session sess-a/
  );

  // 2. Finalized handoff tab CAN be reclaimed by a new session
  await backend.finalizeTabs({
    session_id: "sess-a",
    turn_id: "t1",
    keep: [{ tabId: tabA.id, status: "handoff" }]
  });
  assert.equal(state.attached.has(tabA.id), false);
  const reclaimedHandoff = await backend.claimUserTab({
    session_id: "sess-b",
    turn_id: "t2",
    tabId: tabA.id
  });
  assert.equal(reclaimedHandoff.id, tabA.id);

  // 3. After a service-worker restart (new backend with persisted storage, empty liveSessionIds),
  //    a new session can reclaim an orphaned tab from the old session
  const tabB = await backend.createTab({ session_id: "sess-b", turn_id: "t2" });
  const restartedBackend = await loadBackend(chrome);
  const reclaimedOrphan = await restartedBackend.claimUserTab({
    session_id: "sess-c",
    turn_id: "t3",
    tabId: tabB.id
  });
  assert.equal(reclaimedOrphan.id, tabB.id);

  // 4. closeTab closes only the target tab and leaves sibling tabs intact
  const tabC2 = await restartedBackend.createTab({ session_id: "sess-c", turn_id: "t3" });
  await restartedBackend.attach({ session_id: "sess-c", turn_id: "t3", tabId: tabC2.id });
  const closeRes = await restartedBackend.closeTab({
    session_id: "sess-c",
    turn_id: "t3",
    tabId: tabC2.id
  });
  assert.equal(closeRes.closed, true);
  assert.equal(closeRes.tabId, tabC2.id);
  assert.equal(state.tabs.has(tabC2.id), false);
  assert.equal(state.attached.has(tabC2.id), false);
  assert.equal(state.tabs.has(tabB.id), true);

  console.log("tab-lifecycle.test.mjs: all assertions passed");
}

run().catch((err) => {
  console.error(err);
  process.exit(1);
});
