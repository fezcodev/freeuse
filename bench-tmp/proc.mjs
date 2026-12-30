// CPU and memory of process trees from /proc.
import { readFileSync, readdirSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
const MAC = process.platform === 'darwin';
const HZ = 100;
export function all() {
  const m = new Map();
  if (MAC) {
    for (const l of execFileSync('ps', ['-axww', '-o', 'pid=,ppid=,rss=,time=,command='], { encoding: 'utf8', maxBuffer: 1e8 }).split('\n')) {
      const x = /^\s*(\d+)\s+(\d+)\s+(\d+)\s+([\d:.]+)\s+(.*)$/.exec(l); if (!x) continue;
      m.set(+x[1], { pid: +x[1], ppid: +x[2], rss: x[3] * 1024, cpu: x[4].split(':').reduce((a, v) => a * 60 + +v, 0), cmd: x[5] });
    }
    return m;
  }
  for (const d of readdirSync('/proc')) {
    if (!/^\d+$/.test(d)) continue;
    try {
      const s = readFileSync(`/proc/${d}/stat`, 'utf8'); const f = s.slice(s.lastIndexOf(')') + 2).split(' ');
      m.set(+d, { pid: +d, ppid: +f[1], cpu: (+f[11] + +f[12]) / HZ, rss: +f[21] * 4096, comm: s.slice(s.indexOf('(') + 1, s.lastIndexOf(')')) });
    } catch {}
  }
  return m;
}
export function tree(root) {
  const m = all(); const out = []; const kids = new Map();
  for (const p of m.values()) (kids.get(p.ppid) ?? kids.set(p.ppid, []).get(p.ppid)).push(p);
  const go = (pid) => { const p = m.get(pid); if (p) out.push(p); for (const k of kids.get(pid) ?? []) go(k.pid); }; go(root);
  for (const p of out) { try { const c = p.cmd ?? readFileSync(`/proc/${p.pid}/cmdline`, 'utf8').replace(/\0/g, ' '); p.type = /open-browser-use/.test(c.split(' ')[0]) ? (/ mcp/.test(c) ? 'engine' : 'host') : /--extension-process/.test(c) ? 'extension' : /--type=([\w-]+)/.exec(c)?.[1] ?? (/freeuse\.mjs/.test(c) ? 'bridge' : 'browser'); } catch { p.type = '?'; } }
  return out;
}
export const pss = (pid) => { try { return +/^Pss:\s+(\d+)/m.exec(readFileSync(`/proc/${pid}/smaps_rollup`, 'utf8'))[1] / 1024; } catch { return 0; } };
export const hwm = (pid) => { try { const s = readFileSync(`/proc/${pid}/status`, 'utf8'); return { rss: +/VmRSS:\s+(\d+)/.exec(s)[1] / 1024, hwm: +/VmHWM:\s+(\d+)/.exec(s)[1] / 1024 }; } catch { return null; } };
export const resetHwm = async (pid) => { const { writeFileSync } = await import('node:fs'); try { writeFileSync(`/proc/${pid}/clear_refs`, '5'); } catch {} };
// percent of one core used by each process type over ms
export async function cpu(root, ms) {
  const a = new Map(tree(root).map((p) => [p.pid, p])); const t = performance.now();
  await new Promise((r) => setTimeout(r, ms));
  const dt = (performance.now() - t) / 1000; const o = { total: 0 };
  for (const p of tree(root)) { const d = (p.cpu - (a.get(p.pid)?.cpu ?? 0)) / dt * 100; o[p.type] = +((o[p.type] ?? 0) + d).toFixed(2); o.total += d; }
  o.total = +o.total.toFixed(2); return o;
}
