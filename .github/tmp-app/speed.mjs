// Agents' calls before and after, alternated, over HTTP like a remote agent.
import { readFileSync } from 'node:fs';
const agent = async file => {
  const cfg = JSON.parse(readFileSync(file)), token = readFileSync(cfg.tokenFile, 'utf8').trim();
  let sid, id = 0;
  const rpc = async (method, params) => {
    const r = await fetch(`http://127.0.0.1:${cfg.port}/mcp`, { method: 'POST', headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json', ...(sid ? { 'Mcp-Session-Id': sid } : {}) }, body: JSON.stringify({ jsonrpc: '2.0', id: ++id, method, params }) });
    sid ??= r.headers.get('mcp-session-id');
    const j = await r.json(); if (j.error) throw new Error(j.error.message); return j.result;
  };
  const start = performance.now();
  await rpc('initialize', { protocolVersion: '2025-06-18', capabilities: {}, clientInfo: { name: 'test', version: '1' } });
  return { start, call: async (name, args) => { const t = performance.now(); const r = await rpc('tools/call', { name, arguments: { app: 'com.apple.TextEdit', ...args } }); if (r.isError) throw new Error(JSON.stringify(r.content).slice(0, 300)); return performance.now() - t; } };
};
const files = { before: process.argv[2], after: process.argv[3] };
const calls = {
  'new session and first state': null,
  'state with picture': a => a.call('get_app_state', {}),
  'state without picture': a => a.call('get_app_state', { include_screenshot: false }),
  'query': a => a.call('query', { text: 'README', limit: 5 }),
  'key, read back': a => a.call('press_key', { key: 'Down' }),
  'key, no read back': a => a.call('press_key', { key: 'Up', read_back: false }),
};
const took = Object.fromEntries(Object.keys(calls).map(k => [k, { before: [], after: [] }]));
const agents = { before: await agent(files.before), after: await agent(files.after) };
for (const a of Object.values(agents)) for (let i = 0; i < 5; i++) for (const f of Object.values(calls).filter(Boolean)) await f(a);
for (let i = 0; i < 60; i++) for (const side of i % 2 ? ['before', 'after'] : ['after', 'before'])
  for (const [name, f] of Object.entries(calls)) if (f) took[name][side].push(await f(agents[side]));
for (let i = 0; i < 10; i++) for (const side of i % 2 ? ['before', 'after'] : ['after', 'before']) { const a = await agent(files[side]); await a.call('get_app_state', {}); took['new session and first state'][side].push(performance.now() - a.start); }
const at = (l, p) => l.toSorted((x, y) => x - y)[Math.floor(l.length * p)].toFixed(1).padStart(8);
for (const [name, t] of Object.entries(took)) console.log('SPEED', name.padEnd(28), 'median before', at(t.before, .5), 'after', at(t.after, .5), '| p90 before', at(t.before, .9), 'after', at(t.after, .9), 'ms, n', t.before.length);
