// An agent over HTTP: one session, one line for each answer.
import { readFileSync } from 'node:fs';
const [cfgFile, mode, count = 1, app = 'com.apple.TextEdit'] = process.argv.slice(2);
const cfg = JSON.parse(readFileSync(cfgFile)), token = readFileSync(cfg.tokenFile, 'utf8').trim();
let sid, id = 0;
async function rpc(method, params) {
  const r = await fetch(`http://${cfg.host}:${cfg.port}/mcp`, { method: 'POST', headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json', ...(sid ? { 'Mcp-Session-Id': sid } : {}) }, body: JSON.stringify({ jsonrpc: '2.0', id: ++id, method, params }) });
  sid ??= r.headers.get('mcp-session-id');
  const j = await r.json(); if (j.error) throw new Error(j.error.message); return j.result;
}
await rpc('initialize', { protocolVersion: '2025-06-18', capabilities: {}, clientInfo: { name: 'test', version: '1' } });
for (let i = 0; i < Number(count); i++) {
  const t = performance.now();
  let line;
  try {
    const { content, isError } = await rpc('tools/call', { name: 'get_app_state', arguments: { app } });
    line = `${isError ? 'ERROR' : 'ok'} ${content.some(c => c.type === 'image') ? 'with picture' : 'no picture'}: ${(content.find(c => c.type === 'text')?.text ?? '').replace(/\s+/g, ' ').slice(0, 130)}`;
  } catch (e) { line = `FAILED ${e.message}`; }
  console.log(new Date().toISOString().slice(11, 19), `${(performance.now() - t).toFixed(0)} ms`, line);
  if (i + 1 < Number(count)) await new Promise(r => setTimeout(r, 3000));
}
