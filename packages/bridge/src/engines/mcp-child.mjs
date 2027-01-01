import { spawn } from "node:child_process";
import { createInterface } from "node:readline";
import { NAME, VERSION, childEnv, log } from "../common.mjs";

// Tells the browser engine that this call may overlap others; it runs any other call alone.
export const PARALLEL = "dev.fezco.freeuse/parallel";
export const MAX_PARALLEL = 6;

// An engine's own MCP server over stdio (`ocu mcp`, `obu mcp`), started on demand. The bridge
// forwards its tools as they are; this only speaks the protocol and decides which calls may overlap.
// keysFor(name, args) names what a call uses, such as its tab, and how many calls may use that at
// once: { "tab 12": 1 }. Without it, or when it returns null, a call runs alone.
export class McpChild {
  constructor({ name, command, args = [], env = {}, label = "", missing, startTimeoutMs, keysFor }) {
    Object.assign(this, { name, command, args, env, label, missing, startTimeoutMs, keysFor });
    this.pending = new Map();
    this.nextId = 1;
    this.waiting = []; // calls not sent yet, in order of arrival
    this.running = new Set();
    this.dead = false;
    this.tools = [];
    this.instructions = "";
  }

  async start() {
    this.proc = spawn(this.command, this.args, { env: { ...childEnv(), ...this.env }, stdio: ["pipe", "pipe", "inherit"] });
    const died = (why) => {
      this.dead = true;
      for (const { lose } of this.pending.values()) lose(why);
      this.pending.clear();
    };
    this.proc.on("error", (e) => died(e.code === "ENOENT" ? (this.missing ?? `${this.name} not found`) : `${this.name} failed to start: ${e.message}`));
    this.proc.on("exit", (code, sig) => died(`${this.name} exited (${code ?? sig})`));
    this.proc.stdin.on("error", () => {});
    createInterface({ input: this.proc.stdout }).on("line", (line) => this.onLine(line));
    try {
      const init = await this.request("initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: NAME, version: VERSION } }, this.startTimeoutMs ?? 60_000);
      this.send({ jsonrpc: "2.0", method: "notifications/initialized" });
      this.version = init?.serverInfo?.version ?? "";
      this.instructions = init?.instructions ?? "";
      this.tools = (await this.request("tools/list", {}, this.startTimeoutMs ?? 60_000))?.tools ?? [];
    } catch (e) {
      // Nobody holds a child that failed to start, so it must not keep running.
      await this.close();
      throw e;
    }
    log(`[${this.label}] ${this.name} ${this.version} started`);
    return this;
  }

  send(msg) {
    if (!this.dead) this.proc.stdin.write(JSON.stringify(msg) + "\n");
  }

  onLine(line) {
    let msg;
    try { msg = JSON.parse(line); } catch { return; }
    if (msg.method && msg.id !== undefined) {
      if (msg.method === "ping") return this.send({ jsonrpc: "2.0", id: msg.id, result: {} });
      return this.send({ jsonrpc: "2.0", id: msg.id, error: { code: -32601, message: `unsupported: ${msg.method}` } });
    }
    const p = this.pending.get(msg.id);
    if (!p) return;
    this.pending.delete(msg.id);
    if (msg.error) p.reject(new Error(msg.error.message ?? `${this.name} error`));
    else p.resolve(msg.result);
  }

  request(method, params, timeoutMs = 60_000) {
    if (this.dead) return Promise.reject(new Error(`${this.name} is not running`));
    const id = this.nextId++;
    return new Promise((resolve, reject) => {
      // The request was sent, but its answer never came.
      const lose = (why) => {
        clearTimeout(timer);
        reject(new Error(method !== "tools/call" ? why
          : `${params.name} failed: ${why}. If it changes something, that may have happened anyway, so check before you send it again.`));
      };
      const timer = setTimeout(() => {
        this.pending.delete(id);
        lose(`${this.name} ${method} timed out after ${timeoutMs / 1000} s`);
      }, timeoutMs);
      this.pending.set(id, {
        lose,
        resolve: (v) => { clearTimeout(timer); resolve(v); },
        reject: (e) => { clearTimeout(timer); reject(e); },
      });
      this.send({ jsonrpc: "2.0", id, method, params });
    });
  }

  notify(method, params = {}) {
    this.send({ jsonrpc: "2.0", method, params });
  }

  // tools/call. Calls start in order of arrival, but one does not wait for earlier ones it shares no full key with.
  call(name, args, timeoutMs = 120_000) {
    const keys = this.keysFor?.(name, args) ?? null;
    const run = async () => {
      // An operation can wait here while the user revokes access.
      this.beforeCall?.(name, args);
      return this.request("tools/call", { name, arguments: args, ...(keys ? { _meta: { [PARALLEL]: true } } : {}) }, timeoutMs);
    };
    return new Promise((resolve, reject) => {
      this.waiting.push({ keys, run, resolve, reject });
      this.startCalls();
    });
  }

  startCalls() {
    if ([...this.running].some((c) => !c.keys)) return;
    const users = new Map(); // key -> calls before this one that use it, running or waiting
    const use = (c) => { for (const k in c.keys) users.set(k, (users.get(k) ?? 0) + 1); };
    this.running.forEach(use);
    const start = [];
    for (const c of this.waiting) {
      if (this.running.size + start.length >= MAX_PARALLEL) break;
      if (!c.keys) {
        // It waits for everything before it, and everything after it waits for it.
        if (!this.running.size && c === this.waiting[0]) start.push(c);
        break;
      }
      if (Object.entries(c.keys).every(([k, limit]) => (users.get(k) ?? 0) < limit)) start.push(c);
      use(c);
    }
    if (!start.length) return;
    this.waiting = this.waiting.filter((c) => !start.includes(c));
    for (const c of start) this.running.add(c);
    for (const c of start) {
      c.run().then(c.resolve, c.reject).finally(() => {
        this.running.delete(c);
        this.startCalls();
      });
    }
  }

  async close() {
    const alive = this.proc && this.proc.exitCode === null && this.proc.signalCode === null;
    this.dead = true;
    if (alive) this.proc.kill("SIGTERM");
  }
}
