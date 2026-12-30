// node ab.mjs ROUNDS SCENARIO,... : alternates base and fix, prints median (min–max) over all samples.
import { spawnSync } from 'node:child_process';
const [rounds, list] = [+process.argv[2], process.argv[3].split(',')]; const script = process.argv[4] ?? 'frames.mjs';
const med = (a) => { const s = [...a].sort((x, y) => x - y); return s[s.length >> 1]; };
for (const s of list) {
  const agg = { base: {}, fix: {} }, err = { base: {}, fix: {} }, extra = { base: [], fix: [] };
  for (let r = 0; r < rounds; r++) for (const v of r % 2 ? ['fix', 'base'] : ['base', 'fix']) {
    const p = spawnSync(process.execPath, [new URL(script, import.meta.url).pathname], { env: { ...process.env, SCENARIO: s, REPO: v === 'base' ? process.env.BASE : process.env.FIX }, timeout: 400000, input: '', maxBuffer: 1e8 });
    let o; try { o = JSON.parse(p.stdout.toString().trim().split('\n').at(-1)); } catch { console.log(v, 'run failed', p.stderr.toString().slice(0, 300)); continue; }
    for (const [k, a] of Object.entries(o.ms)) (agg[v][k] ??= []).push(...a); for (const [k, n] of Object.entries(o.err ?? {})) err[v][k] = (err[v][k] ?? 0) + n;
    const { ms, err: _e, scenario, ...x } = o; extra[v].push(x);
  }
  console.log(`\n## ${s}`);
  for (const k of Object.keys(agg.base)) { const b = agg.base[k], f = agg.fix[k] ?? [NaN]; const q = (a) => `${med(a)} (${Math.min(...a)}–${Math.max(...a)})`; console.log(`${k.padEnd(30)} n=${b.length}/${f.length}  before ${q(b)}${err.base[k] ? ` failed ${err.base[k]}` : ''}  after ${q(f)}${err.fix[k] ? ` failed ${err.fix[k]}` : ''}  ${(med(b) / med(f)).toFixed(1)}x`); }
  console.log('base', JSON.stringify(extra.base), '\nfix ', JSON.stringify(extra.fix));
}
