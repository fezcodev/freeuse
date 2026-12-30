// node net.mjs LABEL HOST RUNS NAMES VARIANT=PORT,...: one call per variant, in rotating order. Median [min-max] in ms.
import { httpClient } from './http.mjs'; import { stats } from './env.mjs'; import { readFileSync } from 'node:fs'; import { loadavg } from 'node:os';
const token = readFileSync(new URL('./token', import.meta.url), 'utf8').trim(); const [label, host, runs, names, vs] = process.argv.slice(2);
const V = Object.fromEntries(vs.split(',').map(x => x.split('='))), ks = Object.keys(V), c = {}; const l0 = loadavg()[0]; const agent = (k) => httpClient(`http://${host}:${V[k]}`, token);
for (const k of ks) { c[k] = agent(k); await c[k].init(); }
const one = (k, n) => n === 'tools-list' ? c[k].raw('tools/list', {}) : c[k].call('cdp', { tab_id: 1, method: 'Runtime.evaluate', params: { expression: n } });
for (const k of ks) for (let i = 0; i < 3; i++) await one(k, 'text-16k');
for (const n of names.split(',')) { const S = {}, bad = {}; let why;
  for (let i = 0; i < +runs; i++) for (let j = 0; j < ks.length; j++) { const k = ks[(i + j) % ks.length]; const t = performance.now(); try { await one(k, n); (S[k] ??= []).push(performance.now() - t); } catch (e) { bad[k] = (bad[k] ?? 0) + 1; why = e.cause?.message ?? e.message; } }
  console.log([label, n, ...ks.map(k => { const s = stats(S[k]); return `${k} ${s.p50.toFixed(1)} [${s.min.toFixed(1)}-${s.max.toFixed(1)}]${bad[k] ? ` (${bad[k]} failed)` : ''}`; }), ...(why ? [why] : [])].join(' | ')); }
console.log(`   load ${l0.toFixed(1)} -> ${loadavg()[0].toFixed(1)}`); for (const k of ks) await c[k].close(); process.exit(0);
