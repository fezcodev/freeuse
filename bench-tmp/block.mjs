// While 4 agents fetch the 8 MB result, a fifth pings every 5 ms. node block.mjs HOST ROUNDS
import { httpClient } from './http.mjs'; import { stats } from './env.mjs'; import { readFileSync } from 'node:fs';
const token = readFileSync(new URL('./token', import.meta.url), 'utf8').trim(); const [host, rounds] = process.argv.slice(2);
const mk = async (p) => { const c = httpClient(`http://${host}:${p}`, token); await c.init(); return c; };
const V = { before: 4801, after: 4802 }, R = {};
for (const k in V) R[k] = { big: await Promise.all([1, 2, 3, 4].map(() => mk(V[k]))), ping: [], done: [], bytes: 0 };
for (let i = 0; i < +rounds; i++) for (const k of i % 2 ? ['after', 'before'] : ['before', 'after']) {
  const r = R[k]; let on = true; const t0 = performance.now();
  // Own process for the pings, so that parsing big results here does not count.
  const { spawn } = await import('node:child_process');
  const p = spawn(process.execPath, [new URL('./ping.mjs', import.meta.url).pathname, host, V[k]], { stdio: ['pipe', 'pipe', 'inherit'] });
  let out = ''; p.stdout.on('data', d => out += d); await new Promise(f => p.stdout.once('data', f));
  const t = performance.now(); await Promise.all(r.big.map(c => c.call('cdp', { tab_id: 1, method: 'Runtime.evaluate', params: { expression: 'huge' } }))); r.done.push(performance.now() - t);
  p.stdin.end(); await new Promise(f => p.on('close', f)); r.ping.push(...JSON.parse(out.split('\n')[1]));
}
for (const k in R) console.log(k, 'four big results', JSON.stringify(stats(R[k].done)), 'ping meanwhile', JSON.stringify(stats(R[k].ping)));
for (const k in R) for (const c of R[k].big) await c.close(); process.exit(0);
