// macOS: memory and idle CPU of the app and browser engines with n sessions on one server. node macmem.mjs REPO APP
import { spawn, execFileSync } from 'node:child_process'; import { mkdtempSync, writeFileSync, rmSync } from 'node:fs'; import { join } from 'node:path'; import { httpClient } from './http.mjs';
const [repo, app] = process.argv.slice(2); const dir = mkdtempSync('/tmp/fum-'); const token = 'x'.repeat(40), port = 48123; const sleep = (ms) => new Promise(r => setTimeout(r, ms));
writeFileSync(join(dir, 'token'), token); writeFileSync(join(dir, 'c.json'), JSON.stringify({ apps: { engine: 'open-computer-use', allow: [app] }, tabs: { engine: 'open-browser-use', browser: 'brave' }, host: '127.0.0.1', port, tokenFile: join(dir, 'token'), maxSessions: 64 }));
const srv = spawn(process.execPath, [join(repo, 'bin/freeuse.mjs'), 'serve', '--config', join(dir, 'c.json')], { stdio: ['ignore', 'ignore', 'inherit'] });
const sh = (c, ...a) => { try { return execFileSync(c, a, { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }); } catch (e) { return e.stdout ?? ''; } };
const kids = () => sh('pgrep', '-P', String(srv.pid)).trim().split('\n').filter(Boolean);
const mb = (p) => { const m = /phys_footprint: ([\d.]+) (KB|MB|GB)/.exec(sh('sudo', 'footprint', '-p', p)) ?? /Footprint: ([\d.]+) (KB|MB|GB)/.exec(sh('sudo', 'footprint', '-p', p)); return m ? +m[1] * { KB: 1 / 1024, MB: 1, GB: 1024 }[m[2]] : NaN; };
const cpu = (p) => { const m = /(?:(\d+):)?(\d+):([\d.]+)/.exec(sh('ps', '-o', 'time=', '-p', p)); return m ? ((+m[1] || 0) * 3600 + +m[2] * 60 + +m[3]) * 1000 : 0; };
const show = (l) => { const g = { ocu: [], obu: [] }; for (const p of kids()) g[/computer-use/.test(sh('ps', '-o', 'comm=', '-p', p)) ? 'ocu' : 'obu'].push(mb(p)); const f = (a) => `${a.length} using ${a.reduce((x, y) => x + y, 0).toFixed(0)} MB (each ${(a.reduce((x, y) => x + y, 0) / a.length).toFixed(1)}, max ${Math.max(...a).toFixed(1)})`; console.log(l.padEnd(32), `server ${mb(String(srv.pid)).toFixed(0)} MB | app engines ${f(g.ocu)} | browser engines ${f(g.obu)}`); };
const pressure = () => console.log('  ', sh('sysctl', '-n', 'vm.swapusage').trim(), '| free', /percentage: (\d+%)/.exec(sh('memory_pressure', '-Q'))?.[1]);
try { await sleep(2000); const cs = [];
  for (const n of [1, 4, 8, 16, 32]) {
    while (cs.length < n) { const c = httpClient(`http://127.0.0.1:${port}`, token); await c.init(); await c.raw('tools/list', {}); cs.push(c); }
    await sleep(1000); show(`${n} connected, no call yet`);
    const t = performance.now(); let size = 0; for (let i = 0; i < 3; i++) for (const c of cs) { const r = await c.raw('tools/call', { name: 'get_app_state', arguments: { app } }); if (r.isError) throw new Error(JSON.stringify(r).slice(0, 400)); size = JSON.stringify(r).length; }
    show(`${n} active`); console.log(`   get_app_state ${((performance.now() - t) / 3 / n).toFixed(0)} ms, ${(size / 1024).toFixed(0)} KB`);
    const ps = [String(srv.pid), ...kids()]; const a = ps.map(cpu); await sleep(20000); const b = ps.map(cpu); console.log(`   idle CPU over 20 s: server ${(b[0] - a[0]).toFixed(0)} ms, all engines ${b.slice(1).reduce((x, y, i) => x + y - a[i + 1], 0).toFixed(0)} ms`); pressure();
  } } finally { srv.kill(); await sleep(1000); rmSync(dir, { recursive: true, force: true }); } process.exit(0);
