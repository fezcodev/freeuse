const NATIVE_HOST_NAME = "dev.fezco.freeuse";
const NATIVE_HOST_STATUS_KEY = "OPEN_BROWSER_USE_NATIVE_HOST_STATUS";
const SESSION_STATE_KEY = "OPEN_BROWSER_USE_SESSION_STATE";
const FOCUS_STATE_KEY = "OPEN_BROWSER_USE_FOCUS_STATE";
const WEBMCP_ENABLED_KEY = "OPEN_BROWSER_USE_WEBMCP_ENABLED";
const RECONNECT_ALARM_NAME = "open-browser-use-native-reconnect";
const RECONNECT_ALARM_MS = 6_000;
const QUICK_RECONNECT_DELAYS_MS = [100, 400, 1_600];
const STABLE_CONNECTION_MS = 10_000;
const HEARTBEAT_ALARM_NAME = "open-browser-use-heartbeat";
const DEFAULT_CDP_TIMEOUT_MS = 10_000;
const MAX_CDP_TIMEOUT_MS = 20_000;
const DEFAULT_WEBMCP_TIMEOUT_MS = 10_000;
const DEFAULT_WEBMCP_LIST_TIMEOUT_MS = 5_000;
const WEBMCP_TIMEOUT_GRACE_MS = 1_500;
const CURSOR_ARRIVAL_TIMEOUT_MS = 1_000;
const AUTO_CURSOR_MOVE_THROTTLE_MS = 80;
const AUTO_CURSOR_CLICK_THROTTLE_MS = 40;
const AUTO_CURSOR_KEY_THROTTLE_MS = 250;
const AUTO_CURSOR_EVAL_ENSURE_THROTTLE_MS = 1_000;
const FRAME_HOLD_MS = 500;
const FOCUS_IDLE_MS = 5 * 60_000;
// On macOS background tabs keep drawing by themselves.
const BACKGROUND_TABS_STALL = /Linux/.test(globalThis.navigator?.userAgent);
const FRAME_BOUND_CDP_METHODS = new Set([
  "Input.dispatchMouseEvent",
  "Input.dispatchTouchEvent",
  "Input.synthesizeScrollGesture",
  "Page.captureScreenshot"
]);
// Frames of extensions and of the browser itself stay out of reach.
const WEB_FRAME_URL = /^(https?|about|blob|data):/;
const IFRAME_LOOK_TIMEOUT_MS = 2_000;
const MAX_IFRAME_URL_LENGTH = 200;
const PAGE_DRAW_TIMEOUT_MS = 500;
// These act on the whole tab, or on targets beyond it, also when they are sent to one of its frames.
const TAB_ONLY_CDP_METHODS = /^(Target\.|Emulation\.setFocusEmulationEnabled$|Page\.(start|stop)Screencast$)/i;
const MAX_USER_TABS = 1000;
const DEFAULT_SESSION_GROUP_TITLE = "Task - FreeUse";
const DELIVERABLE_GROUP_TITLE = "✅ FreeUse";
const LEGACY_SESSION_GROUP_TITLE_PATTERN = /^FreeUse [0-9a-f]{8}$/i;
const WEBMCP_CAPABILITY = {
  id: "webmcp",
  description: "Fetch page-defined WebMCP tools bound to the current document and invoke them."
};
const WEBMCP_CONTENT_SCRIPTS = [
  {
    id: "open-browser-use-webmcp-main",
    js: ["content-webmcp-main.js"],
    matches: ["<all_urls>"],
    persistAcrossSessions: false,
    runAt: "document_start",
    world: "MAIN"
  },
  {
    id: "open-browser-use-webmcp-bridge",
    js: ["content-webmcp-bridge.js"],
    matches: ["<all_urls>"],
    persistAcrossSessions: false,
    runAt: "document_start",
    world: "ISOLATED"
  }
];

class JsonRpcPeer {
  constructor(transport, handlers) {
    this.transport = transport;
    this.handlers = handlers;
    this.transport.setMessageCallback((message) => {
      void this.handleMessage(message);
    });
  }

  async handleMessage(message) {
    if (!message || typeof message !== "object" || typeof message.method !== "string") {
      return;
    }
    const id = message.id;
    try {
      const handler = this.handlers[message.method];
      if (typeof handler !== "function") {
        throw new Error(`No handler registered for method: ${message.method}`);
      }
      const result = await handler.call(this.handlers, message.params ?? {});
      if (id !== undefined) {
        this.transport.sendMessage({ jsonrpc: "2.0", id, result: result ?? {} });
      }
    } catch (error) {
      if (id !== undefined) {
        this.transport.sendMessage({
          jsonrpc: "2.0",
          id,
          error: {
            code: -32000,
            message: error instanceof Error ? error.message : String(error)
          }
        });
      }
    }
  }

  sendNotification(method, params) {
    this.transport.sendMessage({ jsonrpc: "2.0", method, params });
  }
}

class NativeTransport {
  constructor(hostName) {
    this.hostName = hostName;
    this.port = null;
    this.messageCallback = null;
    this.reconnectAttempt = 0;
    this.status = {
      hostName: this.hostName,
      lastChecked: Date.now(),
      reconnectAttempt: this.reconnectAttempt,
      state: "disconnected"
    };
    this.connect();
    chrome.alarms.onAlarm.addListener((alarm) => {
      if (alarm.name === RECONNECT_ALARM_NAME && !this.port) {
        this.connect();
      }
    });
  }

  setMessageCallback(callback) {
    this.messageCallback = callback;
  }

  sendMessage(message) {
    if (!this.port) {
      // A reconnect is already scheduled. Scheduling again here would postpone its alarm.
      throw new Error("Native host is disconnected");
    }
    this.port.postMessage(message);
  }

  connect() {
    if (this.port) {
      return;
    }
    try {
      const port = chrome.runtime.connectNative(this.hostName);
      this.port = port;
      const connectedAt = Date.now();
      this.setStatus({ state: "connected" });
      port.onMessage.addListener((message) => {
        this.messageCallback?.(message);
      });
      port.onDisconnect.addListener(() => {
        this.port = null;
        // Only a host that stayed up earns new quick retries, so one that crashes at start cannot loop fast.
        if (Date.now() - connectedAt >= STABLE_CONNECTION_MS) {
          this.reconnectAttempt = 0;
        }
        this.scheduleReconnect(chrome.runtime.lastError?.message ?? "native host disconnected");
      });
    } catch (error) {
      this.port = null;
      this.scheduleReconnect(error instanceof Error ? error.message : String(error));
    }
  }

  scheduleReconnect(error) {
    const quickDelayMs = QUICK_RECONNECT_DELAYS_MS[this.reconnectAttempt];
    this.reconnectAttempt += 1;
    this.setStatus({
      state: "reconnecting",
      error,
      nextRetryMs: quickDelayMs ?? RECONNECT_ALARM_MS,
      reconnectAttempt: this.reconnectAttempt
    });
    if (quickDelayMs !== undefined) {
      setTimeout(() => this.connect(), quickDelayMs);
    }
    // The alarm also wakes a suspended worker, which loses its timers.
    chrome.alarms
      .create(RECONNECT_ALARM_NAME, { periodInMinutes: RECONNECT_ALARM_MS / 60_000 })
      .catch(() => {});
  }

  setStatus(status) {
    this.status = {
      hostName: this.hostName,
      lastChecked: Date.now(),
      reconnectAttempt: this.reconnectAttempt,
      ...status
    };
    chrome.storage.local
      .set({
        [NATIVE_HOST_STATUS_KEY]: this.status
      })
      .catch(() => {});
  }

  getStatus() {
    return this.status;
  }
}

class SessionStore {
  constructor() {
    this.state = { sessions: {}, deliverableGroupId: null };
    this.ready = this.load();
  }

  async load() {
    const stored = await chrome.storage.local.get(SESSION_STATE_KEY);
    const value = stored[SESSION_STATE_KEY];
    if (value && typeof value === "object") {
      this.state = {
        sessions: value.sessions && typeof value.sessions === "object" ? value.sessions : {},
        deliverableGroupId:
          typeof value.deliverableGroupId === "number" ? value.deliverableGroupId : null
      };
      let migrated = false;
      for (const session of Object.values(this.state.sessions)) {
        if (
          session &&
          typeof session === "object" &&
          typeof session.title === "string" &&
          LEGACY_SESSION_GROUP_TITLE_PATTERN.test(session.title)
        ) {
          session.title = DEFAULT_SESSION_GROUP_TITLE;
          migrated = true;
        }
      }
      if (migrated) {
        await this.save();
      }
      if (typeof this.state.deliverableGroupId === "number") {
        await chrome.tabGroups
          .update(this.state.deliverableGroupId, { title: DELIVERABLE_GROUP_TITLE })
          .catch(() => {});
      }
    }
  }

  async save() {
    await chrome.storage.local.set({ [SESSION_STATE_KEY]: this.state });
  }

  async getSession(sessionId) {
    await this.ready;
    const existing = this.state.sessions[sessionId];
    if (existing && typeof existing === "object") {
      return existing;
    }
    const created = {
      chromeGroupId: null,
      title: DEFAULT_SESSION_GROUP_TITLE,
      activeTabId: null,
      tabOrigins: {}
    };
    this.state.sessions[sessionId] = created;
    await this.save();
    return created;
  }

  async removeSession(sessionId) {
    await this.ready;
    delete this.state.sessions[sessionId];
    await this.save();
  }

  async findSessionByGroup(groupId) {
    await this.ready;
    for (const [sessionId, session] of Object.entries(this.state.sessions)) {
      if (session.chromeGroupId === groupId) {
        return { sessionId, session };
      }
    }
    return null;
  }
}

class WebMcpGate {
  constructor() {
    this.enabledValue = false;
    this.applyQueue = Promise.resolve(false);
    this.ready = this.refresh();
    chrome.storage.onChanged?.addListener((changes, areaName) => {
      if (areaName !== "local" || !Object.hasOwn(changes, WEBMCP_ENABLED_KEY)) {
        return;
      }
      const enabled = changes[WEBMCP_ENABLED_KEY]?.newValue !== false;
      this.ready = this.queueApply(enabled);
    });
  }

  async enabled() {
    await this.ready;
    return this.enabledValue;
  }

  async refresh() {
    try {
      const stored = await chrome.storage.local.get(WEBMCP_ENABLED_KEY);
      return await this.queueApply(stored[WEBMCP_ENABLED_KEY] !== false);
    } catch {
      this.enabledValue = false;
      return false;
    }
  }

  queueApply(enabled) {
    this.applyQueue = this.applyQueue
      .catch(() => false)
      .then(async () => await this.apply(enabled));
    return this.applyQueue;
  }

  async apply(enabled) {
    if (
      typeof chrome.scripting?.getRegisteredContentScripts !== "function" ||
      typeof chrome.scripting?.registerContentScripts !== "function" ||
      typeof chrome.scripting?.unregisterContentScripts !== "function"
    ) {
      this.enabledValue = false;
      return false;
    }
    const ids = WEBMCP_CONTENT_SCRIPTS.map((script) => script.id);
    const registered = await chrome.scripting.getRegisteredContentScripts({ ids });
    if (registered.length > 0) {
      await chrome.scripting.unregisterContentScripts({ ids: registered.map((script) => script.id) });
    }
    if (enabled) {
      await chrome.scripting.registerContentScripts(WEBMCP_CONTENT_SCRIPTS);
    }
    this.enabledValue = enabled;
    return enabled;
  }
}

class BrowserBackend {
  constructor({ webMcpGate = null } = {}) {
    this.store = new SessionStore();
    this.webMcpGate = webMcpGate;
    this.attachedTabs = new Set();
    this.activeTabsBySession = new Map();
    this.liveSessionIds = new Set();
    this.cursorByTabId = new Map();
    this.autoCursorTimestampsByTabId = new Map();
    this.focusByTabId = new Map();
    this.focusReady = this.loadFocus();
    this.frameHoldsByTabId = new Map();
    this.clientScreencastTabIds = new Set();
    this.iframesByTabId = new Map(); // tab -> id of a loaded document in an iframe -> debugger session
    this.drawnTabIds = new Set(); // tabs where nothing but mouse input came since the page last drew
    this.downloadFilenamesById = new Map();
    this.downloadUrlsById = new Map();
    this.downloadsById = new Map();
    this.downloadWaiters = new Set();
    this.downloadChangeListeners = new Set();
    this.cursorArrivalWaitersByKey = new Map();
    this.fileChoosersById = new Map();
    this.fileChooserWaitersByTabId = new Map();
    this.nextCursorMoveSequence = 1;
    chrome.debugger.onDetach.addListener((source) => {
      if (typeof source.tabId === "number") {
        this.attachedTabs.delete(source.tabId);
        void this.focusReady.then(() => this.setFocus(source.tabId, null));
        this.forgetFrames(source.tabId);
      }
    });
  }

  ping() {
    return "pong";
  }

  async getInfo() {
    let { extensionInstanceId } = await chrome.storage.local.get("extensionInstanceId");
    if (typeof extensionInstanceId !== "string") {
      extensionInstanceId = crypto.randomUUID();
      await chrome.storage.local.set({ extensionInstanceId });
    }
    const webMcpEnabled = (await this.webMcpGate?.enabled?.()) === true;
    return {
      name: "FreeUse",
      version: chrome.runtime.getManifest().version,
      type: "extension",
      capabilities: {
        tab: webMcpEnabled ? [WEBMCP_CAPABILITY] : []
      },
      metadata: {
        extensionId: chrome.runtime.id,
        extensionInstanceId,
        nativeHostName: NATIVE_HOST_NAME
      }
    };
  }

  async createTab(params) {
    const session = await this.requireSession(params);
    const chromeTab = await createBackgroundTab();
    await this.ensureSessionGroup(session.sessionId, chromeTab.id, "agent");
    await this.setSessionActiveTab(session.sessionId, chromeTab.id);
    return { ...toBrowserTab(chromeTab), active: true };
  }

  async getTabs(params) {
    const session = await this.requireSession(params);
    const tabs = await this.getSessionTabs(session.sessionId);
    return await this.withLogicalActive(session.sessionId, tabs.map(toBrowserTab));
  }

  async getUserTabs(params) {
    await this.requireSession(params);
    const tabs = (await chrome.tabs.query({}))
      .filter(hasTabId)
      .sort(compareLastAccessed)
      .slice(0, MAX_USER_TABS);
    const groupTitles = await readGroupTitles(tabs);
    return tabs.map((tab) => toUserTab(tab, groupTitles));
  }

  /**
   * Search retained history for one or more terms.
   * Merges matches by URL (newest visit wins) and applies a single limit.
   */
  async getUserHistory(params) {
    await this.requireSession(params);
    if (params.queries == null && params.query != null && typeof params.query !== "string") {
      throw new Error("getUserHistory requires query to be a string");
    }
    const queries = params.queries ?? [params.query ?? ""];
    if (!Array.isArray(queries) || queries.length === 0) {
      throw new Error("getUserHistory requires queries to be a non-empty array of strings");
    }
    for (const query of queries) {
      if (typeof query !== "string") {
        throw new Error("getUserHistory requires queries to be a non-empty array of strings");
      }
    }
    const maxResults = optionalPositiveInteger(params.limit ?? undefined, 100, "getUserHistory limit");
    // Chrome searches only the last 24 hours when startTime is omitted.
    const search = { maxResults, startTime: 0 };
    for (const [field, key] of [["from", "startTime"], ["to", "endTime"]]) {
      if (params[field] == null) continue;
      if (typeof params[field] !== "string") {
        throw new Error(`getUserHistory requires ${field} to be a valid date`);
      }
      search[key] = parseDate(params[field], field);
    }
    if (search.endTime !== undefined && search.endTime < search.startTime) {
      throw new Error("getUserHistory requires to >= from");
    }
    const batches = await Promise.all(
      [...new Set(queries)].map((text) => chrome.history.search({ ...search, text }))
    );
    const seenUrls = new Set();
    return batches
      .flat()
      .filter((item) =>
        typeof item?.url === "string" &&
        typeof item.lastVisitTime === "number" &&
        Number.isFinite(new Date(item.lastVisitTime).getTime())
      )
      .sort((left, right) => right.lastVisitTime - left.lastVisitTime)
      .filter(({ url }) => {
        if (seenUrls.has(url)) return false;
        seenUrls.add(url);
        return true;
      })
      .slice(0, maxResults)
      .map((item) => ({
        url: item.url,
        ...(item.title ? { title: item.title } : {}),
        dateVisited: new Date(item.lastVisitTime).toISOString()
      }));
  }

  async claimUserTab(params) {
    const session = await this.requireSession(params);
    const tabId = requireTabId(params, "claimUserTab");
    const tab = await chrome.tabs.get(tabId);
    if (!hasTabId(tab)) {
      throw new Error(`Chrome tab ${tabId} has no id`);
    }
    if (tab.url?.startsWith("chrome://")) {
      throw new Error(`Chrome internal tab ${tabId} cannot be claimed`);
    }
    if (typeof tab.groupId === "number" && tab.groupId !== -1) {
      const owner = await this.store.findSessionByGroup(tab.groupId);
      if (owner && owner.sessionId !== session.sessionId) {
        const ownerHandoffs = Array.isArray(owner.session.handoffTabIds)
          ? owner.session.handoffTabIds
          : [];
        const isOwnerActive =
          this.attachedTabs.has(tabId) ||
          (this.liveSessionIds.has(owner.sessionId) &&
            this.activeTabsBySession.has(owner.sessionId) &&
            !ownerHandoffs.includes(tabId));
        if (isOwnerActive) {
          throw new Error(`Tab ${tabId} is already part of browser session ${owner.sessionId}`);
        }
        // Reclaim orphaned, dead-session, or finalized handoff tabs cleanly.
        delete owner.session.tabOrigins[String(tabId)];
        if (Array.isArray(owner.session.handoffTabIds)) {
          owner.session.handoffTabIds = owner.session.handoffTabIds.filter((id) => id !== tabId);
        }
        if (owner.session.activeTabId === tabId) {
          owner.session.activeTabId = null;
        }
        if (this.activeTabsBySession.get(owner.sessionId) === tabId) {
          this.activeTabsBySession.delete(owner.sessionId);
        }
        this.cursorByTabId.delete(tabId);
        this.autoCursorTimestampsByTabId.delete(tabId);
        if (Object.keys(owner.session.tabOrigins).length === 0) {
          this.liveSessionIds.delete(owner.sessionId);
          await this.store.removeSession(owner.sessionId);
        } else {
          await this.store.save();
        }
      }
    }
    await this.ensureSessionGroup(session.sessionId, tab.id, "user");
    await this.setSessionActiveTab(session.sessionId, tab.id);
    return { ...toBrowserTab(tab), active: true };
  }

  async closeTab(params) {
    const session = await this.requireSession(params);
    await this.requireSessionTab(params, "closeTab");
    const tabId = requireTabId(params, "closeTab");
    await this.detachTab(tabId);
    await chrome.tabs.remove(tabId);
    const sessionState = await this.store.getSession(session.sessionId);
    delete sessionState.tabOrigins[String(tabId)];
    if (Array.isArray(sessionState.handoffTabIds)) {
      sessionState.handoffTabIds = sessionState.handoffTabIds.filter((id) => id !== tabId);
    }
    const remaining = await this.getSessionTabs(session.sessionId);
    const nextTab = remaining.find((tab) => hasTabId(tab) && tab.id !== tabId) ?? null;
    if (nextTab) {
      if (sessionState.activeTabId === tabId) {
        sessionState.activeTabId = nextTab.id;
        this.activeTabsBySession.set(session.sessionId, nextTab.id);
      }
      await this.store.save();
    } else {
      this.activeTabsBySession.delete(session.sessionId);
      this.liveSessionIds.delete(session.sessionId);
      await this.store.removeSession(session.sessionId);
    }
    return { closed: true, tabId };
  }

  async finalizeTabs(params) {
    const session = await this.requireSession(params);
    if (!Array.isArray(params.keep)) {
      throw new Error("finalizeTabs requires keep array");
    }
    const tabs = await this.getSessionTabs(session.sessionId);
    const knownTabIds = new Set(tabs.filter(hasTabId).map((tab) => tab.id));
    const keep = new Map();
    for (const entry of params.keep) {
      if (!entry || typeof entry !== "object") {
        throw new Error("finalizeTabs received invalid tab entry");
      }
      const tabId = requireTabId(entry, "finalizeTabs");
      if (!knownTabIds.has(tabId)) {
        throw new Error(`finalizeTabs cannot keep unknown tab ${tabId}`);
      }
      if (keep.has(tabId)) {
        throw new Error(`finalizeTabs received duplicate tab ${tabId}`);
      }
      const status = entry.status;
      if (status !== "handoff" && status !== "deliverable") {
        throw new Error(`finalizeTabs received invalid status ${String(status)}`);
      }
      keep.set(tabId, status);
    }
    const sessionState = await this.store.getSession(session.sessionId);
    const agentTabsToClose = [];
    const userTabsToRelease = [];
    const deliverableTabs = [];
    const handoffTabs = [];
    for (const tab of tabs) {
      if (!hasTabId(tab)) {
        continue;
      }
      const keptStatus = keep.get(tab.id);
      if (keptStatus === "handoff") {
        handoffTabs.push(tab.id);
        continue;
      }
      if (keptStatus === "deliverable") {
        deliverableTabs.push(tab.id);
        continue;
      }
      if (sessionState.tabOrigins[String(tab.id)] === "agent") {
        agentTabsToClose.push(tab.id);
      } else {
        userTabsToRelease.push(tab.id);
      }
    }
    // Detach every disposition, including handoff tabs we keep alive: leaving a
    // tab attached keeps Chrome's "started debugging this browser" banner up
    // after the turn ends. The debugger re-attaches lazily on the next CDP call
    // (the CLI runner and background handlers attach on demand), so dropping it
    // here is loss-free while clearing the banner.
    await this.detachMany([
      ...agentTabsToClose,
      ...userTabsToRelease,
      ...deliverableTabs,
      ...handoffTabs
    ]);
    if (agentTabsToClose.length > 0) {
      await chrome.tabs.remove(agentTabsToClose.length === 1 ? agentTabsToClose[0] : agentTabsToClose);
    }
    if (userTabsToRelease.length > 0 && chrome.tabs.ungroup) {
      await chrome.tabs.ungroup(userTabsToRelease.length === 1 ? userTabsToRelease[0] : userTabsToRelease);
    }
    if (deliverableTabs.length > 0) {
      await this.moveToDeliverables(deliverableTabs);
    }
    for (const tabId of [...agentTabsToClose, ...userTabsToRelease, ...deliverableTabs, ...handoffTabs]) {
      if (!handoffTabs.includes(tabId)) {
        delete sessionState.tabOrigins[String(tabId)];
      }
      this.cursorByTabId.delete(tabId);
      this.autoCursorTimestampsByTabId.delete(tabId);
    }
    if (handoffTabs.length > 0) {
      sessionState.handoffTabIds = [...handoffTabs];
      sessionState.activeTabId = handoffTabs.includes(sessionState.activeTabId)
        ? sessionState.activeTabId
        : handoffTabs[0];
      this.activeTabsBySession.set(session.sessionId, sessionState.activeTabId);
      await this.store.save();
    } else {
      this.activeTabsBySession.delete(session.sessionId);
      this.liveSessionIds.delete(session.sessionId);
      await this.store.removeSession(session.sessionId);
    }
    for (const tabId of [...userTabsToRelease, ...deliverableTabs]) {
      void this.publishCursorState(tabId);
    }
    for (const tabId of handoffTabs) {
      void this.hideCursorOverlay(tabId);
    }
  }

  async nameSession(params) {
    const session = await this.requireSession(params);
    const name = typeof params.name === "string" && params.name.trim() ? params.name.trim() : DEFAULT_SESSION_GROUP_TITLE;
    const sessionState = await this.store.getSession(session.sessionId);
    sessionState.title = name;
    await this.store.save();
    if (typeof sessionState.chromeGroupId === "number") {
      await chrome.tabGroups.update(sessionState.chromeGroupId, { title: name }).catch(() => {});
    }
  }

  async attach(params) {
    await this.requireSessionTab(params, "attach");
    const tabId = requireTabId(params, "attach");
    if (!this.attachedTabs.has(tabId)) {
      try {
        await chrome.debugger.attach({ tabId }, "1.3");
      } catch (error) {
        if (!String(error?.message ?? error).includes("Another debugger")) {
          throw error;
        }
      }
      this.attachedTabs.add(tabId);
    }
  }

  async detach(params) {
    await this.requireSessionTab(params, "detach");
    const tabId = requireTabId(params, "detach");
    await this.detachTab(tabId);
  }

  // Brave runs iframes of other sites apart from the page, each with a debugger session of its own.
  // Nothing attaches to them until an agent asks for this list.
  async getFrames(params) {
    await this.requireSessionTab(params, "getFrames");
    const tabId = requireTabId(params, "getFrames");
    if (!this.attachedTabs.has(tabId)) {
      throw new Error("Debugger unattached");
    }
    const sessions = new Map();
    this.iframesByTabId.set(tabId, sessions);
    return await withTimeout(DEFAULT_CDP_TIMEOUT_MS, async () => {
      // The browser names only frames that are new to it, so it has to let go of all of them first.
      await setAutoAttach({ tabId }, false);
      return await this.findFrames({ tabId }, sessions);
    });
  }

  async findFrames(parent, sessions) {
    const found = [];
    const listen = (source, method, event) => {
      if (
        method === "Target.attachedToTarget" &&
        source.tabId === parent.tabId &&
        source.sessionId === parent.sessionId &&
        event.targetInfo.type === "iframe"
      ) {
        found.push(event);
      }
    };
    chrome.debugger.onEvent.addListener(listen);
    try {
      // The browser names the frames before it answers.
      await setAutoAttach(parent, true);
    } finally {
      chrome.debugger.onEvent.removeListener(listen);
    }
    const lists = await Promise.all(
      found.map(async ({ sessionId, targetInfo }) => {
        const target = { tabId: parent.tabId, sessionId };
        try {
          const { url, loaderId } = await withTimeout(IFRAME_LOOK_TIMEOUT_MS, () => readFrame(target));
          if (!WEB_FRAME_URL.test(url)) {
            return [];
          }
          sessions.set(loaderId, sessionId);
          return [{ id: loaderId, url: shortUrl(url) }, ...(await this.findFrames(target, sessions))];
        } catch {
          // Without any id, the agent's next command would leave out the frame and reach the page.
          return WEB_FRAME_URL.test(targetInfo.url)
            ? [{ id: "", url: shortUrl(targetInfo.url), error: "This frame did not answer. List the frames again." }]
            : [];
        }
      })
    );
    return lists.flat();
  }

  // The id stands for one loaded document, so that nothing reaches whatever the frame loads next.
  async requireFrame(tabId, frameId) {
    const target = { tabId, sessionId: this.iframesByTabId.get(tabId)?.get(frameId) };
    const frame = target.sessionId ? await readFrame(target).catch(() => null) : null;
    if (frame?.loaderId !== frameId) {
      throw new Error(
        `Tab ${tabId} has no frame ${frameId} now: it is gone, or it has loaded again. Nothing was sent. Call page_info with frames: true for the frames and their new ids.`
      );
    }
    return target;
  }

  // By the last drawn picture the browser decides if a mouse command to the page meets an iframe. Right
  // after a scroll it would reach the iframe that was there before, so the page has to draw first.
  async drawBeforeMouse(tabId, method, commandParams) {
    const isMouse = method === "Input.dispatchMouseEvent";
    if (isMouse && !this.drawnTabIds.has(tabId)) {
      await withTimeout(PAGE_DRAW_TIMEOUT_MS, () =>
        this.evaluateJavascript(tabId, "new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(() => done())))", true)
      ).catch(() => {});
    }
    if (isMouse && commandParams.type !== "mouseWheel") {
      this.drawnTabIds.add(tabId);
    } else {
      this.drawnTabIds.delete(tabId);
    }
  }

  async executeCdp(params) {
    const session = await this.requireSession(params);
    const { frameId, sessionId: _, ...target } =
      params.target && typeof params.target === "object" ? params.target : {};
    const tabId = target.tabId;
    const inFrame = frameId !== undefined;
    if (inFrame && (typeof tabId !== "number" || typeof frameId !== "string")) {
      throw new Error("A frame needs its id and its tab");
    }
    if (inFrame && TAB_ONLY_CDP_METHODS.test(params.method)) {
      throw new Error(`${params.method} is for the whole tab. Send it without a frame`);
    }
    let tab;
    if (typeof tabId === "number") {
      tab = await this.requireSessionTab({ ...params, tabId }, "executeCdp");
      if (!this.attachedTabs.has(tabId)) {
        throw new Error("Debugger unattached");
      }
      this.focusBeforeInput(tabId, params.method, params.automatic === true);
    }
    const timeoutMs =
      typeof params.timeoutMs === "number" && params.timeoutMs > 0
        ? Math.min(params.timeoutMs, MAX_CDP_TIMEOUT_MS)
        : DEFAULT_CDP_TIMEOUT_MS;
    const run = () => withTimeout(timeoutMs, async (isLate) => {
      if (params.method === "Target.getTargets") {
        return { targetInfos: await chrome.debugger.getTargets() };
      }
      if (typeof params.method !== "string") {
        throw new Error("executeCdp requires method");
      }
      const commandParams = params.commandParams ?? {};
      if (inFrame) {
        this.drawnTabIds.delete(tabId);
        const frame = await this.requireFrame(tabId, frameId);
        // The caller was told that it failed, and may have gone on.
        if (isLate()) return;
        return await chrome.debugger.sendCommand(frame, params.method, commandParams);
      }
      if (typeof tabId === "number" && params.method === "Page.captureScreenshot") {
        const shouldHide = this.hasVisibleCursorOverlay(tabId);
        if (shouldHide) {
          await this.setCursorCaptureHidden(tabId, true);
        }
        try {
          return await chrome.debugger.sendCommand(target, params.method, commandParams);
        } finally {
          if (shouldHide) {
            await this.setCursorCaptureHidden(tabId, false);
          }
        }
      }
      if (typeof tabId === "number") {
        if (this.iframesByTabId.get(tabId)?.size) {
          await this.drawBeforeMouse(tabId, params.method, commandParams);
          if (isLate()) return;
        }
        void this.syncCursorForCdp(session.sessionId, params.turn_id, tabId, params.method, commandParams);
      }
      return await chrome.debugger.sendCommand(target, params.method, commandParams);
    });
    if (typeof tabId !== "number" || !BACKGROUND_TABS_STALL) {
      return await run();
    }
    if (params.method === "Page.startScreencast") {
      this.releaseFrames(tabId);
      const result = await run();
      this.clientScreencastTabIds.add(tabId);
      return result;
    }
    if (params.method === "Page.stopScreencast") {
      this.clientScreencastTabIds.delete(tabId);
    }
    if (!FRAME_BOUND_CDP_METHODS.has(params.method) || (await this.isInFront(tab))) {
      return await run();
    }
    return await this.withFrames(tabId, run);
  }

  // Without focus a background tab answers a mouse command only after 5 seconds, and the wheel never.
  // Not awaited: the debugger runs a tab's commands in order. The client's own choice stands.
  focusBeforeInput(tabId, method, automatic) {
    if (method === "Emulation.setFocusEmulationEnabled") {
      if (!automatic) {
        this.setFocus(tabId, "client");
      } else if (this.focusByTabId.get(tabId)?.state !== "client") {
        this.setFocus(tabId, "on");
      }
    } else if (method?.startsWith("Input.") && !this.focusByTabId.has(tabId)) {
      this.switchFocus(tabId, true);
    }
  }

  // The debugger and its focus emulation outlive this worker, so a restarted one has to know about them.
  async loadFocus() {
    const stored = await chrome.storage.session?.get(FOCUS_STATE_KEY).catch(() => {});
    for (const [tabId, state] of stored?.[FOCUS_STATE_KEY] ?? []) {
      this.focusByTabId.set(tabId, { state, usedAt: Date.now() });
    }
  }

  // "on" and "released" are FreeUse's own, "client" is the client's choice, null forgets the tab.
  setFocus(tabId, state) {
    if (state) {
      this.focusByTabId.set(tabId, { state, usedAt: Date.now() });
    } else if (!this.focusByTabId.delete(tabId)) {
      return;
    }
    const states = [...this.focusByTabId].map(([id, focus]) => [id, focus.state]);
    chrome.storage.session?.set({ [FOCUS_STATE_KEY]: states }).catch(() => {});
  }

  switchFocus(tabId, enabled) {
    this.setFocus(tabId, enabled ? "on" : "released");
    chrome.debugger
      .sendCommand({ tabId }, "Emulation.setFocusEmulationEnabled", { enabled })
      .catch(() => {});
  }

  async useTab(tabId) {
    await this.focusReady;
    const focus = this.focusByTabId.get(tabId);
    if (focus?.state === "released") {
      this.switchFocus(tabId, true);
    } else if (focus) {
      focus.usedAt = Date.now();
    }
  }

  // With focus a background tab runs at full speed, also when its agent is gone.
  releaseIdleTabs() {
    for (const [tabId, focus] of this.focusByTabId) {
      if (focus.state === "on" && Date.now() - focus.usedAt >= FOCUS_IDLE_MS) {
        this.switchFocus(tabId, false);
      }
    }
  }

  async isInFront(tab) {
    return tab.active && (await chrome.windows.get(tab.windowId).catch(() => null))?.focused === true;
  }

  // Chromium gives a tab that is not on screen at most one frame a second, and these commands
  // wait for frames. A one-pixel screencast keeps them coming without showing or focusing the tab.
  async withFrames(tabId, run) {
    if (this.clientScreencastTabIds.has(tabId)) {
      return await run();
    }
    let hold = this.frameHoldsByTabId.get(tabId);
    if (!hold) {
      hold = { running: 0, timer: undefined };
      this.frameHoldsByTabId.set(tabId, hold);
      // Not awaited: the debugger runs a tab's commands in order.
      chrome.debugger
        .sendCommand({ tabId }, "Page.startScreencast", {
          format: "jpeg",
          quality: 1,
          maxWidth: 1,
          maxHeight: 1,
          everyNthFrame: 1_000_000
        })
        .catch(() => {});
    }
    clearTimeout(hold.timer);
    hold.running += 1;
    try {
      return await run();
    } finally {
      hold.running -= 1;
      if (hold.running === 0 && this.frameHoldsByTabId.get(tabId) === hold) {
        hold.timer = setTimeout(() => this.releaseFrames(tabId), FRAME_HOLD_MS);
      }
    }
  }

  releaseFrames(tabId) {
    const hold = this.frameHoldsByTabId.get(tabId);
    if (!hold) {
      return;
    }
    clearTimeout(hold.timer);
    this.frameHoldsByTabId.delete(tabId);
    chrome.debugger.sendCommand({ tabId }, "Page.stopScreencast").catch(() => {});
  }

  // Detaching the debugger ends its screencast, and its sessions in iframes.
  forgetFrames(tabId) {
    clearTimeout(this.frameHoldsByTabId.get(tabId)?.timer);
    this.frameHoldsByTabId.delete(tabId);
    this.clientScreencastTabIds.delete(tabId);
    this.iframesByTabId.delete(tabId);
    this.drawnTabIds.delete(tabId);
  }

  hasVisibleCursorOverlay(tabId) {
    if (this.cursorByTabId.has(tabId)) {
      return true;
    }
    for (const activeTabId of this.activeTabsBySession.values()) {
      if (activeTabId === tabId) {
        return true;
      }
    }
    return false;
  }

  async setCursorCaptureHidden(tabId, hidden) {
    try {
      await chrome.tabs.sendMessage(tabId, {
        type: "OPEN_BROWSER_USE_CURSOR_CAPTURE_HIDDEN",
        hidden: hidden === true
      });
    } catch {}
  }

  async hideCursorOverlay(tabId) {
    try {
      await chrome.tabs.sendMessage(tabId, {
        type: "OPEN_BROWSER_USE_CURSOR_STATE",
        state: {
          cursor: null,
          isVisible: false,
          sessionId: null,
          turnId: null
        }
      });
    } catch {}
  }

  async syncCursorForCdp(sessionId, turnId, tabId, method, commandParams) {
    try {
      const nowMs = Date.now();
      const times = this.autoCursorTimestampsByTabId.get(tabId) ?? {
        move: 0,
        click: 0,
        key: 0,
        ensure: 0
      };
      if (method === "Input.dispatchMouseEvent") {
        const type = commandParams?.type;
        const x = commandParams?.x;
        const y = commandParams?.y;
        if (!Number.isFinite(x) || !Number.isFinite(y) || (x === 0 && y === 0)) {
          return;
        }
        const isClick = type === "mousePressed";
        if (!isClick && type !== "mouseMoved" && type !== "mouseWheel") {
          return;
        }
        if (isClick) {
          if (nowMs - times.click < AUTO_CURSOR_CLICK_THROTTLE_MS) {
            return;
          }
          times.click = nowMs;
          times.move = nowMs;
        } else {
          if (nowMs - times.move < AUTO_CURSOR_MOVE_THROTTLE_MS) {
            return;
          }
          times.move = nowMs;
        }
        this.autoCursorTimestampsByTabId.set(tabId, times);
        if (!(await this.ensureCursorContentScript(sessionId, tabId))) {
          return;
        }
        const moveSequence = this.nextCursorMoveSequence;
        this.nextCursorMoveSequence += 1;
        const cursor = { moveSequence, visible: true, x, y };
        this.cursorByTabId.set(tabId, cursor);
        await chrome.tabs.sendMessage(tabId, {
          type: "OPEN_BROWSER_USE_CURSOR",
          sessionId,
          turnId,
          moveSequence,
          x,
          y,
          visible: true,
          click: isClick
        });
        return;
      }
      if (method === "Input.dispatchKeyEvent") {
        const type = commandParams?.type;
        if (type !== "keyDown" && type !== "rawKeyDown" && type !== "char") {
          return;
        }
        if (nowMs - times.key < AUTO_CURSOR_KEY_THROTTLE_MS) {
          return;
        }
        times.key = nowMs;
        this.autoCursorTimestampsByTabId.set(tabId, times);
        if (!(await this.ensureCursorContentScript(sessionId, tabId))) {
          return;
        }
        await chrome.tabs.sendMessage(tabId, {
          type: "OPEN_BROWSER_USE_CURSOR_FOCUS",
          sessionId,
          turnId
        });
        return;
      }
      if (method === "Runtime.evaluate") {
        if (nowMs - times.ensure < AUTO_CURSOR_EVAL_ENSURE_THROTTLE_MS) {
          return;
        }
        times.ensure = nowMs;
        this.autoCursorTimestampsByTabId.set(tabId, times);
        await this.publishCursorState(tabId);
      }
    } catch {}
  }

  async webmcp_list_tools(params) {
    const tabId = requireWebMcpTabId(params, "webmcp_list_tools");
    await this.requireSessionTab({ ...params, tabId }, "webmcp_list_tools");
    await this.requireWebMcpEnabled();
    const result = await this.sendWebMcpRequest(
      tabId,
      { action: "list" },
      DEFAULT_WEBMCP_LIST_TIMEOUT_MS + WEBMCP_TIMEOUT_GRACE_MS
    );
    if (!result || typeof result !== "object" || !Array.isArray(result.tools)) {
      throw new Error("WebMCP list response did not include tools");
    }
    return result;
  }

  async webmcp_invoke_tool(params) {
    const tabId = requireWebMcpTabId(params, "webmcp_invoke_tool");
    await this.requireSessionTab({ ...params, tabId }, "webmcp_invoke_tool");
    await this.requireWebMcpEnabled();
    const toolName = requireNonEmptyString(params.tool_name, "webmcp_invoke_tool requires tool_name");
    const registrationId = requireNonEmptyString(
      params.registration_id,
      "webmcp_invoke_tool requires registration_id"
    );
    if (!Object.hasOwn(params, "input")) {
      throw new Error("webmcp_invoke_tool requires input");
    }
    const timeoutMs = optionalPositiveInteger(
      params.timeout_ms,
      DEFAULT_WEBMCP_TIMEOUT_MS,
      "webmcp_invoke_tool timeout_ms"
    );
    const result = await this.sendWebMcpRequest(
      tabId,
      {
        action: "invoke",
        tool_name: toolName.trim(),
        ...(typeof params.tool_description === "string"
          ? { tool_description: params.tool_description }
          : {}),
        ...(typeof params.tool_title === "string" ? { tool_title: params.tool_title } : {}),
        registration_id: registrationId.trim(),
        input: params.input,
        timeout_ms: timeoutMs
      },
      timeoutMs + WEBMCP_TIMEOUT_GRACE_MS
    );
    if (!result || typeof result !== "object" || !Object.hasOwn(result, "result")) {
      throw new Error("WebMCP invoke response did not include result");
    }
    return result;
  }

  async moveMouse(params) {
    const session = await this.requireSession(params);
    await this.requireSessionTab(params, "moveMouse");
    const tabId = requireTabId(params, "moveMouse");
    if (!Number.isFinite(params.x) || !Number.isFinite(params.y)) {
      throw new Error("moveMouse requires finite x and y");
    }
    const cursorReady = await this.ensureCursorContentScript(session.sessionId, tabId);
    if (!cursorReady) {
      throw new Error(`Cannot inject cursor content script into tab ${tabId}`);
    }
    const moveSequence = this.nextCursorMoveSequence;
    this.nextCursorMoveSequence += 1;
    const cursor = {
      moveSequence,
      visible: true,
      x: params.x,
      y: params.y
    };
    this.cursorByTabId.set(tabId, cursor);
    const arrivalWaiter =
      params.waitForArrival === false
        ? null
        : this.createCursorArrivalWaiter(params.session_id, params.turn_id, moveSequence);
    try {
      await chrome.tabs.sendMessage(tabId, {
        type: "OPEN_BROWSER_USE_CURSOR",
        sessionId: params.session_id,
        turnId: params.turn_id,
        moveSequence,
        x: cursor.x,
        y: cursor.y,
        visible: cursor.visible
      });
      await arrivalWaiter?.promise;
    } catch (error) {
      arrivalWaiter?.cancel();
      throw error;
    }
  }

  async waitForFileChooser(params) {
    await this.requireSessionTab(params, "waitForFileChooser");
    const tabId = requireTabId(params, "waitForFileChooser");
    if (!this.attachedTabs.has(tabId)) {
      await this.attach(params);
    }
    const timeoutMs =
      typeof params.timeoutMs === "number" && params.timeoutMs > 0
        ? params.timeoutMs
        : DEFAULT_CDP_TIMEOUT_MS;
    const waitForEvent = this.waitForFileChooserEvent(tabId);
    try {
      await chrome.debugger.sendCommand({ tabId }, "Page.setInterceptFileChooserDialog", {
        enabled: true
      });
      return await withTimeout(timeoutMs, () => waitForEvent);
    } finally {
      this.fileChooserWaitersByTabId.delete(tabId);
      await chrome.debugger
        .sendCommand({ tabId }, "Page.setInterceptFileChooserDialog", { enabled: false })
        .catch(() => {});
    }
  }

  async setFileChooserFiles(params) {
    await this.requireSession(params);
    if (typeof params.fileChooserId !== "string" || params.fileChooserId === "") {
      throw new Error("setFileChooserFiles requires fileChooserId");
    }
    const chooser = this.fileChoosersById.get(params.fileChooserId);
    if (!chooser) {
      throw new Error(`Unknown file chooser id "${params.fileChooserId}"`);
    }
    await this.requireSessionTab({ ...params, tabId: chooser.tabId }, "setFileChooserFiles");
    if (!Array.isArray(params.files) || params.files.length === 0) {
      throw new Error("setFileChooserFiles requires at least one file");
    }
    const files = params.files.map((file) => {
      if (typeof file !== "string" || file === "") {
        throw new Error("setFileChooserFiles files must be non-empty strings");
      }
      return file;
    });
    if (!chooser.isMultiple && files.length > 1) {
      throw new Error("File chooser does not accept multiple files");
    }
    await chrome.debugger.sendCommand({ tabId: chooser.tabId }, "DOM.setFileInputFiles", {
      backendNodeId: chooser.backendNodeId,
      files
    });
    this.fileChoosersById.delete(params.fileChooserId);
  }

  async waitForDownload(params) {
    await this.requireSessionTab(params, "waitForDownload");
    const timeoutMs =
      typeof params.timeoutMs === "number" && params.timeoutMs > 0
        ? params.timeoutMs
        : DEFAULT_CDP_TIMEOUT_MS;
    const download = await this.waitForDownloadChange(
      (change) =>
        change.status === "started" ||
        change.status === "in_progress" ||
        change.status === "complete",
      timeoutMs,
      "Timed out waiting for download."
    );
    return { downloadId: download.id };
  }

  async downloadPath(params) {
    await this.requireSession(params);
    if (typeof params.downloadId !== "string" || params.downloadId === "") {
      throw new Error("downloadPath requires downloadId");
    }
    const current = this.downloadsById.get(params.downloadId);
    if (current?.status === "complete") {
      return { path: current.filename ?? null };
    }
    if (current?.status === "failed" || current?.status === "canceled") {
      return { path: null };
    }
    const timeoutMs =
      typeof params.timeoutMs === "number" && params.timeoutMs > 0
        ? params.timeoutMs
        : DEFAULT_CDP_TIMEOUT_MS;
    const download = await this.waitForDownloadChange(
      (change) =>
        change.id === params.downloadId &&
        (change.status === "complete" || change.status === "failed" || change.status === "canceled"),
      timeoutMs,
      `Timed out waiting for download ${params.downloadId}.`
    );
    return { path: download.status === "complete" ? download.filename ?? null : null };
  }

  async readClipboardText(params) {
    await this.requireSessionTab(params, "readClipboardText");
    const tabId = requireTabId(params, "readClipboardText");
    if (!this.attachedTabs.has(tabId)) {
      await this.attach(params);
    }
    const text = await this.evaluateJavascript(tabId, "navigator.clipboard.readText()", true);
    return { text: typeof text === "string" ? text : "" };
  }

  async writeClipboardText(params) {
    await this.requireSessionTab(params, "writeClipboardText");
    const tabId = requireTabId(params, "writeClipboardText");
    if (typeof params.text !== "string") {
      throw new Error("writeClipboardText requires text");
    }
    if (!this.attachedTabs.has(tabId)) {
      await this.attach(params);
    }
    await this.evaluateJavascript(tabId, `navigator.clipboard.writeText(${JSON.stringify(params.text)})`, true);
  }

  async readClipboard(params) {
    await this.requireSessionTab(params, "readClipboard");
    const tabId = requireTabId(params, "readClipboard");
    if (!this.attachedTabs.has(tabId)) {
      await this.attach(params);
    }
    const items = await this.evaluateJavascript(
      tabId,
      `((async () => {
        const clipboardItems = await navigator.clipboard.read();
        return await Promise.all(clipboardItems.map(async (item) => {
          const entries = await Promise.all(item.types.map(async (type) => {
            const blob = await item.getType(type);
            if (type.startsWith("text/")) {
              return { mime_type: type, text: await blob.text() };
            }
            const base64 = await new Promise((resolve, reject) => {
              const reader = new FileReader();
              reader.onerror = () => reject(reader.error);
              reader.onload = () => resolve(String(reader.result).split(",")[1] || "");
              reader.readAsDataURL(blob);
            });
            return { mime_type: type, base64 };
          }));
          return { entries, presentation_style: item.presentationStyle ?? "unspecified" };
        }));
      })())`,
      true
    );
    return { items: Array.isArray(items) ? items : [] };
  }

  async writeClipboard(params) {
    await this.requireSessionTab(params, "writeClipboard");
    const tabId = requireTabId(params, "writeClipboard");
    if (!Array.isArray(params.items)) {
      throw new Error("writeClipboard requires items");
    }
    if (!this.attachedTabs.has(tabId)) {
      await this.attach(params);
    }
    await this.evaluateJavascript(
      tabId,
      `((async (items) => {
        const clipboardItems = items.map((item) => {
          const entries = {};
          for (const entry of item.entries ?? []) {
            const mime = entry.mime_type;
            if (!mime) continue;
            if (entry.text !== undefined) {
              entries[mime] = new Blob([entry.text], { type: mime });
            } else if (entry.base64 !== undefined) {
              const binary = atob(entry.base64);
              const bytes = new Uint8Array(binary.length);
              for (let index = 0; index < binary.length; index += 1) {
                bytes[index] = binary.charCodeAt(index);
              }
              entries[mime] = new Blob([bytes], { type: mime });
            }
          }
          return new ClipboardItem(entries, { presentationStyle: item.presentation_style ?? "unspecified" });
        });
        await navigator.clipboard.write(clipboardItems);
      })(${JSON.stringify(params.items)}))`,
      true
    );
  }

  async turnEnded(params) {
    const session = await this.requireSession(params);
    const tabs = await this.getSessionTabs(session.sessionId);
    await this.detachMany(tabs.filter(hasTabId).map((tab) => tab.id));
    this.activeTabsBySession.delete(session.sessionId);
    this.liveSessionIds.delete(session.sessionId);
    for (const tab of tabs) {
      if (hasTabId(tab)) {
        this.cursorByTabId.delete(tab.id);
        this.autoCursorTimestampsByTabId.delete(tab.id);
      }
    }
    const sessionState = await this.store.getSession(session.sessionId);
    sessionState.activeTabId = null;
    await this.store.save();
    await Promise.allSettled(tabs.filter(hasTabId).map((tab) => this.publishCursorState(tab.id)));
  }

  async executeUnhandledCommand(params) {
    throw new Error(`FreeUse does not support command "${params.type}"`);
  }

  addDownloadChangeListener(listener) {
    this.downloadChangeListeners.add(listener);
    return () => this.downloadChangeListeners.delete(listener);
  }

  handleDownloadCreated(item) {
    if (!this.isBrowserControlActive() || !Number.isInteger(item?.id)) {
      return;
    }
    const filename = typeof item.filename === "string" ? item.filename : "";
    const url =
      typeof item.finalUrl === "string" ? item.finalUrl : typeof item.url === "string" ? item.url : "";
    this.downloadFilenamesById.set(item.id, filename);
    this.downloadUrlsById.set(item.id, url);
    this.emitDownloadChange({
      id: String(item.id),
      filename,
      url,
      status: "started"
    });
  }

  handleDownloadChanged(delta) {
    if (!Number.isInteger(delta?.id)) {
      return;
    }
    const filename =
      typeof delta.filename?.current === "string"
        ? delta.filename.current
        : this.downloadFilenamesById.get(delta.id);
    const url = this.downloadUrlsById.get(delta.id);
    if (typeof filename !== "string" || typeof url !== "string") {
      return;
    }
    this.downloadFilenamesById.set(delta.id, filename);
    const status = downloadStatus(delta);
    if (!status) {
      return;
    }
    this.emitDownloadChange({
      id: String(delta.id),
      filename,
      url,
      status
    });
    if (status === "complete" || status === "failed" || status === "canceled") {
      this.downloadFilenamesById.delete(delta.id);
      this.downloadUrlsById.delete(delta.id);
    }
  }

  notifyCursorArrived(params) {
    const moveSequence = params?.moveSequence;
    if (!Number.isInteger(moveSequence)) {
      return false;
    }
    const waiter = this.cursorArrivalWaitersByKey.get(cursorArrivalKey(params.sessionId, params.turnId, moveSequence));
    waiter?.();
    return Boolean(waiter);
  }

  handleCdpEvent(source, method, params) {
    if (method !== "Page.fileChooserOpened" || typeof source?.tabId !== "number") {
      return;
    }
    const waiter = this.fileChooserWaitersByTabId.get(source.tabId);
    waiter?.resolve(params ?? {});
  }

  waitForFileChooserEvent(tabId) {
    if (this.fileChooserWaitersByTabId.has(tabId)) {
      throw new Error(`Already waiting for file chooser in tab ${tabId}`);
    }
    return new Promise((resolve, reject) => {
      this.fileChooserWaitersByTabId.set(tabId, {
        resolve: (event) => {
          this.fileChooserWaitersByTabId.delete(tabId);
          if (!Number.isInteger(event.backendNodeId)) {
            reject(new Error("File chooser event did not include backendNodeId"));
            return;
          }
          const fileChooserId = crypto.randomUUID();
          const chooser = {
            tabId,
            backendNodeId: event.backendNodeId,
            isMultiple: event.mode === "selectMultiple"
          };
          this.fileChoosersById.set(fileChooserId, chooser);
          resolve({
            fileChooserId,
            isMultiple: chooser.isMultiple
          });
        }
      });
    });
  }

  readCursorOverlayState(tabId) {
    for (const [sessionId, activeTabId] of this.activeTabsBySession) {
      if (activeTabId === tabId) {
        return {
          cursor: this.cursorByTabId.get(tabId) ?? null,
          isVisible: true,
          sessionId,
          turnId: null
        };
      }
    }
    return {
      cursor: null,
      isVisible: false,
      sessionId: null,
      turnId: null
    };
  }

  isBrowserControlActive() {
    return this.activeTabsBySession.size > 0;
  }

  createCursorArrivalWaiter(sessionId, turnId, moveSequence) {
    const key = cursorArrivalKey(sessionId, turnId, moveSequence);
    let timeoutId;
    let resolvePromise;
    const resolve = () => {
      if (timeoutId !== undefined) {
        clearTimeout(timeoutId);
      }
      this.cursorArrivalWaitersByKey.delete(key);
      resolvePromise?.();
    };
    const promise = new Promise((resolveInner) => {
      resolvePromise = resolveInner;
      timeoutId = setTimeout(resolve, CURSOR_ARRIVAL_TIMEOUT_MS);
      this.cursorArrivalWaitersByKey.set(key, resolve);
    });
    return { promise, cancel: resolve };
  }

  emitDownloadChange(change) {
    this.downloadsById.set(change.id, {
      ...(this.downloadsById.get(change.id) ?? {}),
      ...change
    });
    for (const waiter of [...this.downloadWaiters]) {
      if (waiter.predicate(change)) {
        waiter.resolve(change);
      }
    }
    for (const listener of this.downloadChangeListeners) {
      listener(change);
    }
  }

  waitForDownloadChange(predicate, timeoutMs, timeoutMessage) {
    for (const change of this.downloadsById.values()) {
      if (predicate(change)) {
        return Promise.resolve(change);
      }
    }
    return new Promise((resolve, reject) => {
      const waiter = {
        predicate,
        resolve: (change) => {
          cleanup();
          resolve(change);
        }
      };
      const cleanup = () => {
        clearTimeout(timeoutId);
        this.downloadWaiters.delete(waiter);
      };
      const timeoutId = setTimeout(() => {
        cleanup();
        reject(new Error(timeoutMessage));
      }, timeoutMs);
      this.downloadWaiters.add(waiter);
    });
  }

  async evaluateJavascript(tabId, expression, awaitPromise) {
    const result = await chrome.debugger.sendCommand({ tabId }, "Runtime.evaluate", {
      expression,
      returnByValue: true,
      awaitPromise
    });
    if (result.exceptionDetails) {
      throw new Error(result.exceptionDetails.text ?? "JavaScript evaluation failed");
    }
    return result.result?.value;
  }

  async ensureSessionGroup(sessionId, tabId, origin) {
    const session = await this.store.getSession(sessionId);
    let groupId = session.chromeGroupId;
    if (typeof groupId === "number") {
      try {
        await chrome.tabGroups.get(groupId);
        await chrome.tabs.group({ groupId, tabIds: [tabId] });
      } catch {
        groupId = null;
      }
    }
    if (typeof groupId !== "number") {
      groupId = await chrome.tabs.group({ tabIds: [tabId] });
      session.chromeGroupId = groupId;
    }
    session.tabOrigins[String(tabId)] = origin;
    await this.store.save();
    await chrome.tabGroups.update(groupId, {
      title: session.title,
      color: "blue",
      collapsed: false
    });
  }

  async setSessionActiveTab(sessionId, tabId) {
    const session = await this.store.getSession(sessionId);
    session.activeTabId = tabId;
    if (Array.isArray(session.handoffTabIds)) {
      session.handoffTabIds = session.handoffTabIds.filter((id) => id !== tabId);
    }
    this.activeTabsBySession.set(sessionId, tabId);
    await this.store.save();
    await this.publishCursorState(tabId);
  }

  async getSessionTabs(sessionId) {
    const session = await this.store.getSession(sessionId);
    if (typeof session.chromeGroupId !== "number") {
      return [];
    }
    try {
      return (await chrome.tabs.query({ groupId: session.chromeGroupId })).filter(
        (tab) => hasTabId(tab) && !tab.url?.startsWith("chrome://")
      );
    } catch {
      await this.store.removeSession(sessionId);
      return [];
    }
  }

  async requireSession(params) {
    if (!params || typeof params !== "object") {
      throw new Error("Missing browser session params");
    }
    if (typeof params.session_id !== "string") {
      throw new Error("Missing required browser session_id");
    }
    if (typeof params.turn_id !== "string") {
      throw new Error("Missing required browser turn_id");
    }
    await this.store.getSession(params.session_id);
    this.liveSessionIds.add(params.session_id);
    return { sessionId: params.session_id, turnId: params.turn_id };
  }

  async requireSessionTab(params, command) {
    const session = await this.requireSession(params);
    const tabId = requireTabId(params, command);
    const tab = (await this.getSessionTabs(session.sessionId)).find(({ id }) => id === tabId);
    if (!tab) {
      throw new Error(`Tab ${tabId} is not part of browser session ${session.sessionId}`);
    }
    await this.useTab(tabId);
    return tab;
  }

  async withLogicalActive(sessionId, tabs) {
    if (tabs.length === 0) {
      return tabs;
    }
    const session = await this.store.getSession(sessionId);
    let activeTabId = this.activeTabsBySession.get(sessionId) ?? session.activeTabId;
    if (!tabs.some((tab) => tab.id === activeTabId)) {
      activeTabId = tabs.find((tab) => tab.active)?.id ?? tabs[0].id;
      await this.setSessionActiveTab(sessionId, activeTabId);
    } else if (!this.activeTabsBySession.has(sessionId)) {
      this.activeTabsBySession.set(sessionId, activeTabId);
    }
    return tabs.map((tab) => ({ ...tab, active: tab.id === activeTabId }));
  }

  async moveToDeliverables(tabIds) {
    if (!Array.isArray(tabIds) || tabIds.length === 0) {
      return;
    }

    const tabRecords = await Promise.all(
      tabIds.map((id) => chrome.tabs.get(id).catch(() => null))
    );
    const tabsByWindow = new Map();
    for (const tab of tabRecords) {
      if (!tab || typeof tab.id !== "number" || typeof tab.windowId !== "number") continue;
      const arr = tabsByWindow.get(tab.windowId) ?? [];
      arr.push(tab.id);
      tabsByWindow.set(tab.windowId, arr);
    }
    if (tabsByWindow.size === 0) {
      return;
    }

    const storedGroupId = this.store.state.deliverableGroupId;
    let lastGroupId = null;

    for (const [windowId, windowTabIds] of tabsByWindow) {
      const existingGroups = await chrome.tabGroups
        .query({ windowId, title: DELIVERABLE_GROUP_TITLE })
        .catch(() => []);

      let primaryGroupId = null;
      if (existingGroups.length > 0) {
        const preferred =
          existingGroups.find((g) => g.id === storedGroupId) ??
          existingGroups.reduce((min, g) => (g.id < min.id ? g : min), existingGroups[0]);
        primaryGroupId = preferred.id;

        for (const group of existingGroups) {
          if (group.id === primaryGroupId) continue;
          const dupTabs = await chrome.tabs.query({ groupId: group.id }).catch(() => []);
          const dupTabIds = dupTabs
            .map((t) => t.id)
            .filter((id) => typeof id === "number");
          if (dupTabIds.length > 0) {
            await chrome.tabs
              .group({ groupId: primaryGroupId, tabIds: dupTabIds })
              .catch(() => {});
          }
        }
      }

      if (typeof primaryGroupId === "number") {
        try {
          await chrome.tabs.group({ groupId: primaryGroupId, tabIds: windowTabIds });
        } catch {
          primaryGroupId = null;
        }
      }

      if (typeof primaryGroupId !== "number") {
        primaryGroupId = await chrome.tabs.group({ tabIds: windowTabIds });
      }

      await chrome.tabGroups
        .update(primaryGroupId, {
          title: DELIVERABLE_GROUP_TITLE,
          color: "green",
          collapsed: false
        })
        .catch(() => {});

      lastGroupId = primaryGroupId;
    }

    if (typeof lastGroupId === "number") {
      this.store.state.deliverableGroupId = lastGroupId;
      await this.store.save();
    }
  }

  async detachMany(tabIds) {
    await Promise.allSettled(tabIds.map((tabId) => this.detachTab(tabId)));
  }

  async detachTab(tabId) {
    try {
      await chrome.debugger.detach({ tabId });
    } finally {
      this.attachedTabs.delete(tabId);
      this.setFocus(tabId, null);
      this.forgetFrames(tabId);
      for (const [fileChooserId, chooser] of this.fileChoosersById) {
        if (chooser.tabId === tabId) {
          this.fileChoosersById.delete(fileChooserId);
        }
      }
      this.cursorByTabId.delete(tabId);
      this.autoCursorTimestampsByTabId.delete(tabId);
    }
  }

  async ensureCursorContentScript(sessionId, tabId) {
    try {
      const response = await chrome.tabs.sendMessage(tabId, { type: "OPEN_BROWSER_USE_PING" });
      if (response?.ok) {
        return true;
      }
    } catch {}
    try {
      await chrome.scripting.executeScript({
        target: { tabId },
        files: ["content-cursor.js"]
      });
      return true;
    } catch {
      return false;
    }
  }

  async requireWebMcpEnabled() {
    if ((await this.webMcpGate?.enabled?.()) !== true) {
      throw new Error("WebMCP capability is disabled");
    }
  }

  async sendWebMcpRequest(tabId, request, timeoutMs) {
    await this.ensureWebMcpContentScripts(tabId);
    const response = await withWebMcpTimeout(timeoutMs, async () => {
      return await chrome.tabs.sendMessage(tabId, {
        type: "OPEN_BROWSER_USE_WEBMCP_REQUEST",
        ...request
      });
    });
    if (response?.ok !== true) {
      throw new Error(
        typeof response?.error === "string" ? response.error : "WebMCP page bridge request failed"
      );
    }
    return response.result;
  }

  async ensureWebMcpContentScripts(tabId) {
    try {
      const response = await chrome.tabs.sendMessage(tabId, {
        type: "OPEN_BROWSER_USE_WEBMCP_PING"
      });
      if (response?.ok === true) {
        return;
      }
    } catch {}

    try {
      await chrome.scripting.executeScript({
        files: ["content-webmcp-main.js"],
        target: { tabId },
        world: "MAIN"
      });
      await chrome.scripting.executeScript({
        files: ["content-webmcp-bridge.js"],
        target: { tabId },
        world: "ISOLATED"
      });
    } catch (error) {
      throw new Error(
        `Cannot inject WebMCP bridge into tab ${tabId}: ${error instanceof Error ? error.message : String(error)}`
      );
    }

    try {
      const response = await chrome.tabs.sendMessage(tabId, {
        type: "OPEN_BROWSER_USE_WEBMCP_PING"
      });
      if (response?.ok === true) {
        return;
      }
    } catch {}
    throw new Error(`WebMCP bridge is unavailable in tab ${tabId}`);
  }

  async publishCursorState(tabId) {
    if (!(await this.ensureCursorContentScript(null, tabId))) {
      return false;
    }
    try {
      const response = await chrome.tabs.sendMessage(tabId, {
        type: "OPEN_BROWSER_USE_CURSOR_STATE",
        state: this.readCursorOverlayState(tabId)
      });
      return response?.ok === true;
    } catch {
      return false;
    }
  }
}

function hasTabId(tab) {
  return typeof tab?.id === "number";
}

function toBrowserTab(tab) {
  return {
    id: tab.id,
    title: tab.title,
    active: tab.active,
    url: tab.url
  };
}

function toUserTab(tab, groupTitles) {
  const lastAccessed =
    typeof tab.lastAccessed === "number" && Number.isFinite(tab.lastAccessed)
      ? new Date(tab.lastAccessed).toISOString()
      : undefined;
  const groupTitle =
    typeof tab.groupId === "number" && tab.groupId !== -1 ? groupTitles.get(tab.groupId) : undefined;
  return {
    id: tab.id,
    ...(tab.title ? { title: tab.title } : {}),
    ...(tab.url ? { url: tab.url } : {}),
    ...(lastAccessed ? { lastOpened: lastAccessed } : {}),
    ...(groupTitle ? { tabGroup: groupTitle } : {})
  };
}

function requireTabId(params, command) {
  if (!Number.isInteger(params.tabId)) {
    throw new Error(`${command} requires an integer tabId`);
  }
  return params.tabId;
}

function requireWebMcpTabId(params, command) {
  const candidate = params?.tabId ?? params?.tab_id;
  if (Number.isInteger(candidate) && candidate >= 0) {
    return candidate;
  }
  if (typeof candidate === "string" && /^\d+$/.test(candidate)) {
    const parsed = Number(candidate);
    if (Number.isSafeInteger(parsed)) {
      return parsed;
    }
  }
  throw new Error(`${command} requires integer tabId`);
}

function requireNonEmptyString(value, message) {
  if (typeof value !== "string" || !value.trim()) {
    throw new Error(message);
  }
  return value;
}

function optionalPositiveInteger(value, fallback, field) {
  if (value === undefined) {
    return fallback;
  }
  if (!Number.isInteger(value) || value <= 0) {
    throw new Error(`${field} must be a positive integer`);
  }
  return value;
}

async function createBackgroundTab() {
  const windowId = await chooseWindowId();
  if (typeof windowId === "number") {
    const tab = await chrome.tabs.create({ active: false, url: "about:blank", windowId });
    if (hasTabId(tab)) {
      return tab;
    }
  }
  const win = await chrome.windows.create({
    focused: false,
    type: "normal",
    url: "about:blank"
  });
  const tab = win.tabs?.find(hasTabId);
  if (!tab) {
    throw new Error("Created Chrome window has no tab");
  }
  return tab;
}

async function chooseWindowId() {
  const windows = await chrome.windows.getAll({ windowTypes: ["normal"] });
  const focused = windows.find((win) => win.focused && typeof win.id === "number");
  return focused?.id ?? windows.find((win) => typeof win.id === "number")?.id ?? null;
}

async function readGroupTitles(tabs) {
  const ids = new Set(
    tabs
      .map((tab) => tab.groupId)
      .filter((groupId) => typeof groupId === "number" && groupId !== -1)
  );
  const entries = await Promise.all(
    [...ids].map(async (groupId) => {
      try {
        const group = await chrome.tabGroups.get(groupId);
        return group.title ? [groupId, group.title] : null;
      } catch {
        return null;
      }
    })
  );
  return new Map(entries.filter(Boolean));
}

function compareLastAccessed(left, right) {
  const byLastAccessed = (right.lastAccessed ?? 0) - (left.lastAccessed ?? 0);
  if (byLastAccessed !== 0) {
    return byLastAccessed;
  }
  const byWindow = (left.windowId ?? 0) - (right.windowId ?? 0);
  return byWindow !== 0 ? byWindow : (left.index ?? 0) - (right.index ?? 0);
}

function parseDate(value, field) {
  const timestamp = Date.parse(value);
  if (Number.isNaN(timestamp)) {
    throw new Error(`getUserHistory requires ${field} to be a valid date`);
  }
  return timestamp;
}

function downloadStatus(delta) {
  switch (delta.state?.current) {
    case "complete":
      return "complete";
    case "interrupted":
      return delta.error?.current === "USER_CANCELED" ? "canceled" : "failed";
    case "in_progress":
      return "in_progress";
    default:
      return undefined;
  }
}

function cursorArrivalKey(sessionId, turnId, moveSequence) {
  return `${sessionId}:${turnId}:${moveSequence}`;
}

async function setAutoAttach(target, autoAttach) {
  await chrome.debugger.sendCommand(target, "Target.setAutoAttach", {
    autoAttach,
    waitForDebuggerOnStart: false,
    flatten: true,
    ...(autoAttach ? { filter: [{ type: "iframe" }] } : {})
  });
}

async function readFrame(target) {
  return (await chrome.debugger.sendCommand(target, "Page.getFrameTree")).frameTree.frame;
}

function shortUrl(url) {
  return url.length > MAX_IFRAME_URL_LENGTH ? `${url.slice(0, MAX_IFRAME_URL_LENGTH)}…` : url;
}

async function withTimeout(timeoutMs, fn) {
  let timeout;
  let late = false;
  try {
    return await Promise.race([
      fn(() => late),
      new Promise((_, reject) => {
        timeout = setTimeout(() => {
          late = true;
          reject(new Error(`Timed out after ${timeoutMs}ms waiting for CDP command.`));
        }, timeoutMs);
      })
    ]);
  } finally {
    clearTimeout(timeout);
  }
}

async function withWebMcpTimeout(timeoutMs, fn) {
  let timeout;
  try {
    return await Promise.race([
      fn(),
      new Promise((_, reject) => {
        timeout = setTimeout(() => {
          reject(new Error(`Timed out after ${timeoutMs}ms waiting for WebMCP page bridge.`));
        }, timeoutMs);
      })
    ]);
  } finally {
    clearTimeout(timeout);
  }
}

function startHeartbeat(peer, backend) {
  chrome.alarms.create(HEARTBEAT_ALARM_NAME, { periodInMinutes: 0.5 }).catch(() => {});
  chrome.alarms.onAlarm.addListener((alarm) => {
    if (alarm.name === HEARTBEAT_ALARM_NAME) {
      safeSendNotification(peer, "heartbeat", { at: new Date().toISOString() });
      backend.releaseIdleTabs();
      void backend.getInfo().catch(() => {});
    }
  });
}

chrome.runtime.onInstalled.addListener(async () => {
  const { extensionInstanceId } = await chrome.storage.local.get("extensionInstanceId");
  if (typeof extensionInstanceId !== "string") {
    await chrome.storage.local.set({ extensionInstanceId: crypto.randomUUID() });
  }
});

const webMcpGate = new WebMcpGate();
const backend = new BrowserBackend({ webMcpGate });
const transport = new NativeTransport(NATIVE_HOST_NAME);
const peer = new JsonRpcPeer(transport, backend);
chrome.runtime.onMessage.addListener((message, sender, sendResponse) => {
  if (message?.type === "GET_NATIVE_HOST_STATUS") {
    const status = transport.getStatus();
    sendResponse({ ok: status.state === "connected", status, error: status.error });
    return true;
  }
  if (message?.type === "GET_OPEN_BROWSER_USE_CURSOR_STATE") {
    const tabId = typeof sender.tab?.id === "number" ? sender.tab.id : -1;
    sendResponse({ ok: true, state: backend.readCursorOverlayState(tabId) });
    return true;
  }
  if (message?.type === "OPEN_BROWSER_USE_CURSOR_ARRIVED") {
    sendResponse({ ok: backend.notifyCursorArrived(message) });
    return true;
  }
  return false;
});
chrome.debugger.onEvent.addListener((source, method, params) => {
  backend.handleCdpEvent(source, method, params);
  safeSendNotification(peer, "onCDPEvent", { source, method, params });
});
backend.addDownloadChangeListener((change) => {
  safeSendNotification(peer, "onDownloadChange", change);
});
chrome.downloads.onCreated.addListener((item) => {
  backend.handleDownloadCreated(item);
});
chrome.downloads.onChanged.addListener((delta) => {
  backend.handleDownloadChanged(delta);
});
startHeartbeat(peer, backend);

function safeSendNotification(peer, method, params) {
  try {
    peer.sendNotification(method, params);
  } catch {}
}
