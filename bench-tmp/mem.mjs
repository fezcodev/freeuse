// Memory and idle CPU of one private server with n active sessions. node mem.mjs REPO  (Linux: PSS; macOS: ps RSS / footprint)
import { spawn, execFileSync } from 'node:child_process'; import { mkdtempSync, writeFileSync, readFileSync, rmSync } from 'node:fs'; import { tmpdir } from 'node:os'; import { join } from 'node:path';
import { httpClient } from './http.mjs';
const repo = process.argv[2]; const dir = mkdtempSync(join(tmpdir(), 'fum-')); const token = 'x'.repeat(40); const port = 48000 + Math.floor(Math.random() * 900); const sleep = (ms) => new Promise(r => setTimeout(r, ms));
writeFileSync(join(dir, 'token'), token);
writeFileSync(join(dir, 'c.json'), JSON.stringify({ apps: { engine: 'off' }, tabs: { engine: 'open-browser-use', browser: 'brave' }, host: '127.0.0.1', port, tokenFile: join(dir, 'token'), obuSocket: join(dir, 's'), maxSessions: 64 }));
const env = { ...process.env, HOME: dir };
const host = spawn(process.execPath, [new URL('./fakehost.mjs', import.meta.url).pathname, join(dir, 's'), process.env.PAYLOADS]);
const srv = spawn(process.execPath, [join(repo, 'bin/freeuse.mjs'), 'serve', '--config', join(dir, 'c.json')], { env, stdio: 'ignore' });
const kids = () => execFileSync('pgrep', ['-P', srv.pid]).toString().trim().split('\n').filter(Boolean);
const pss = (p) => +/^Pss:\s+(\d+)/m.exec(readFileSync(`/proc/${p}/smaps_rollup`, 'utf8'))[1] / 1024;
const cpu = (p) => { const f = readFileSync(`/proc/${p}/stat`, 'utf8').split(') ')[1].split(' '); return (+f[11] + +f[12]) * 10; };
const show = (l) => { const k = kids(); const e = k.map(pss); const sum = e.reduce((a, b) => a + b, 0); console.log(l.padEnd(34), `server ${pss(srv.pid).toFixed(0)} MB | ${k.length} engines ${sum.toFixed(0)} MB, ${(sum / k.length).toFixed(1)} each (max ${Math.max(...e).toFixed(1)})`); };
try {
  await sleep(1500); const cs = [];
  console.log('server alone', pss(srv.pid).toFixed(0), 'MB');
  for (const n of [1, 4, 8, 16, 32, 64]) {
    while (cs.length < n) { const c = httpClient(`http://127.0.0.1:${port}`, token); await c.init(); await c.raw('tools/list', {}); cs.push(c); }
    show(`${n} connected, no call yet`);
    const ex = (c, x) => c.call('cdp', { tab_id: 1, method: 'Runtime.evaluate', params: { expression: x } });
    for (let i = 0; i < 5; i++) for (const c of cs) { await ex(c, 'small-eval'); await ex(c, 'long-page'); await ex(c, 'screenshot'); }
    show(`${n} active, in turn`);
    const t = performance.now(); for (let i = 0; i < 3; i++) await Promise.all(cs.map(c => ex(c, 'screenshot'))); const took = performance.now() - t;
    show(`${n} active, all at once (${(took / 3).toFixed(0)} ms)`);
    const a = [srv.pid, ...kids()].map(cpu); await sleep(10000); const b = [srv.pid, ...kids()].map(cpu); console.log(`   idle CPU over 10 s: server ${b[0] - a[0]} ms, engines ${b.slice(1).reduce((x, y) => x + y, 0) - a.slice(1).reduce((x, y) => x + y, 0)} ms`);
  }
} finally { srv.kill(); host.kill(); await sleep(500); rmSync(dir, { recursive: true, force: true }); }
process.exit(0);
