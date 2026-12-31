// New sessions only, several builds, in changing order.
import { readFileSync } from 'node:fs';
const sides = Object.fromEntries(process.argv.slice(2).map(f => [f.split('/').at(-1).replace('.json', ''), f]));
const names = Object.keys(sides), took = Object.fromEntries(names.map(n => [n, { open: [], list: [], first: [], all: [] }]));
async function once(name) {
  const cfg = JSON.parse(readFileSync(sides[name])), token = readFileSync(cfg.tokenFile, 'utf8').trim();
  let sid, id = 0;
  const rpc = async (method, params) => {
    const r = await fetch(`http://127.0.0.1:${cfg.port}/mcp`, { method: 'POST', headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json', ...(sid ? { 'Mcp-Session-Id': sid } : {}) }, body: JSON.stringify({ jsonrpc: '2.0', id: ++id, method, params }) });
    sid ??= r.headers.get('mcp-session-id');
    const j = await r.json(); if (j.error || j.result.isError) throw new Error(JSON.stringify(j).slice(0, 300));
  };
  const t = [performance.now()], mark = () => t.push(performance.now());
  await rpc('initialize', { protocolVersion: '2025-06-18', capabilities: {}, clientInfo: { name: 'test', version: '1' } }); mark();
  await rpc('tools/list', {}); mark();
  await rpc('tools/call', { name: 'get_app_state', arguments: { app: 'com.apple.TextEdit' } }); mark();
  await fetch(`http://127.0.0.1:${cfg.port}/mcp`, { method: 'DELETE', headers: { Authorization: `Bearer ${token}`, 'Mcp-Session-Id': sid } }).catch(() => {});
  const x = took[name]; x.open.push(t[1] - t[0]); x.list.push(t[2] - t[1]); x.first.push(t[3] - t[2]); x.all.push(t[3] - t[0]);
}
for (const n of names) for (let i = 0; i < 3; i++) await once(n);
for (const n of names) for (const l of Object.values(took[n])) l.length = 0;
for (let i = 0; i < 60; i++) for (let k = 0; k < names.length; k++) await once(names[(i + (i % 2 ? names.length - 1 - k : k)) % names.length]);
const med = l => l.toSorted((a, b) => a - b)[l.length >> 1].toFixed(1).padStart(7);
for (const n of names) console.log('SPEED session', n.padEnd(10), Object.entries(took[n]).map(([k, l]) => `${k} ${med(l)}`).join('  '), 'ms, n 60');
