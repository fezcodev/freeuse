// When and how often the extension reconnects to its native host, on a fake clock.

import { readFile } from "node:fs/promises";
import { test } from "node:test";
import assert from "node:assert/strict";
import vm from "node:vm";

const source = await readFile(new URL("./background.js", import.meta.url), "utf8");
const transportSource = source.slice(0, source.indexOf("class SessionStore"));

// lifetimeMs(n): how long the nth host stays up, or undefined for good.
function startTransport(lifetimeMs) {
  const start = 1_000_000;
  let now = start;
  let alarmListener;
  let alarmPeriodMs;
  let onDisconnect;
  const jobs = new Map();
  const starts = [];
  const at = (key, delayMs, run) => jobs.set(key, { due: now + delayMs, run });
  const fireAlarm = (name) => {
    at("alarm", alarmPeriodMs, () => fireAlarm(name));
    alarmListener({ name });
  };
  const chrome = {
    alarms: {
      async create(name, { periodInMinutes }) {
        alarmPeriodMs = Math.round(periodInMinutes * 60_000);
        at("alarm", alarmPeriodMs, () => fireAlarm(name));
      },
      onAlarm: { addListener: (listener) => { alarmListener = listener; } }
    },
    runtime: {
      connectNative() {
        starts.push(now - start);
        const life = lifetimeMs(starts.length);
        const port = {
          onMessage: { addListener() {} },
          onDisconnect: { addListener: (listener) => { onDisconnect = listener; } },
          postMessage() {}
        };
        if (life !== undefined) at("host", life, () => onDisconnect());
        return port;
      }
    },
    storage: { local: { async set() {} } }
  };
  const context = vm.createContext({
    chrome,
    Date: { now: () => now },
    setTimeout: (run, delayMs) => at(Symbol("timer"), delayMs, run)
  });
  vm.runInContext(`${transportSource}\nglobalThis.transport = new NativeTransport("test");`, context);
  return {
    transport: context.transport,
    starts,
    advance(ms) {
      const end = now + ms;
      for (;;) {
        const [key, job] = [...jobs].sort((a, b) => a[1].due - b[1].due)[0] ?? [];
        if (!job || job.due > end) break;
        jobs.delete(key);
        now = job.due;
        job.run();
      }
      now = end;
    }
  };
}

test("reconnects 100 ms after a host that was up for a while dies, each time", () => {
  const { transport, starts, advance } = startTransport((n) => (n < 3 ? 20_000 : undefined));
  advance(60_000);
  assert.deepEqual(starts, [0, 20_100, 40_200]);
  assert.equal(transport.getStatus().state, "connected");
});

test("a host that dies at every start gets three quick retries, then only the alarm", () => {
  const { transport, starts, advance } = startTransport(() => 0);
  advance(21_000);
  assert.deepEqual(starts, [0, 100, 500, 2_100, 8_100, 14_100, 20_100]);
  const { state, reconnectAttempt, nextRetryMs } = transport.getStatus();
  assert.deepEqual({ state, reconnectAttempt, nextRetryMs }, { state: "reconnecting", reconnectAttempt: 7, nextRetryMs: 6_000 });
});

test("messages sent while disconnected neither delay the reconnect nor use up retries", () => {
  const { transport, starts, advance } = startTransport((n) => (n < 6 ? 0 : undefined));
  for (let i = 0; i < 300; i++) {
    advance(50);
    if (!transport.port) assert.throws(() => transport.sendMessage({}), /disconnected/);
  }
  assert.deepEqual(starts, [0, 100, 500, 2_100, 8_100, 14_100]);
  assert.equal(transport.getStatus().state, "connected");
});
