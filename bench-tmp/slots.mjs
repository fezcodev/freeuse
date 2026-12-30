// Agents sharing one server; each reconnects once on "unknown session", as pi does. node slots.mjs HOST SCENARIO ROUNDS PORT=LABEL...
import { httpClient } from './http.mjs'; import { stats } from './env.mjs'; import { readFileSync } from 'node:fs';
const token = readFileSync(new URL('./token', import.meta.url), 'utf8').trim(); const [host, what, rounds, ...ports] = process.argv.slice(2);
const sleep = (ms) => new Promise(r => setTimeout(r, ms));
const agent = async (port) => { const a = { lost: 0, failed: 0, t: [] }; const mk = async () => { const c = a.c = httpClient(`http://${host}:${port}`, token); await c.init(); await c.raw('tools/list', {}); };
  try { await mk(); } catch (e) { a.join = e.message.slice(0, 40); } const go = () => a.c.call('cdp', { tab_id: 1, method: 'Runtime.evaluate', params: { expression: 'small-eval' } });
  a.call = async () => { const t = performance.now(); try { try { await go(); } catch (e) { if (!/^404/.test(e.message)) throw e; a.lost++; await mk(); await go(); } a.t.push(performance.now() - t); } catch (e) { a.failed++; a.why = e.message.slice(0, 60); } }; return a; };
const sum = (l, as) => console.log(l, JSON.stringify(stats(as.flatMap(a => a.t))), `lost ${as.reduce((x, a) => x + a.lost, 0)}, failed ${as.reduce((x, a) => x + a.failed, 0)} of ${as.reduce((x, a) => x + a.t.length + a.failed, 0)}`, as.find(a => a.why)?.why ?? '', as.some(a => a.join) ? `${as.filter(a => a.join).length} FAILED TO CONNECT` : '');
const end = (as) => Promise.all(as.map(a => a.c.close()));
const P = ports.map(p => p.split('=')); const all = async (n, p) => { const as = []; for (let i = 0; i < n; i++) as.push(await agent(p)); return as; };
if (what === 'turns') for (const n of [4, 5, 8, 16, 32]) for (const [p, l] of P) { const as = await all(n, p); for (let r = 0; r < +rounds; r++) for (const a of as) await a.call(); sum(`${l} | ${n} agents in turn |`, as); await end(as); }
// 4 agents work; before each round one more connects and never calls anything.
if (what === 'starters') for (const [p, l] of P) { const as = await all(4, p), idle = []; for (const a of as) await a.call(); for (let r = 0; r < +rounds; r++) { idle.push(await agent(p)); await sleep(+(process.env.PAUSE ?? 0)); for (const a of as) await a.call(); } sum(`${l} | 4 working, ${rounds} connect only |`, as); await end([...as, ...idle]); }
// N agents already use every slot. Then others connect at the same time, and everybody calls.
if (what === 'crowd') for (const [p, l] of P) { const slots = +l.match(/\d+/)[0]; for (const more of [2, 4]) { const as = await all(slots, p); for (const a of as) await a.call(); as.push(...await Promise.all(Array.from({ length: more }, () => agent(p))));
  for (const a of as) { a.t = []; a.lost = 0; } await Promise.all(as.map(async (a, i) => { for (let r = 0; r < +rounds; r++) { await sleep(100 + (i * 37 + r * 53) % 400); await a.call(); } })); sum(`${l} | ${slots} at work, ${more} join, all at once |`, as); await end(as); } }
process.exit(0);
