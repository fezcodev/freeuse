// Private FreeUse + Chromium instance for measurements: own HOME, profile, native host, socket and port.
import { execSync, spawn } from 'node:child_process';
import { createHash, randomBytes } from 'node:crypto';
import { mkdirSync, mkdtempSync, rmSync, writeFileSync, readFileSync, existsSync, readdirSync } from 'node:fs';
import { createServer } from 'node:http';
import { homedir, tmpdir } from 'node:os';
import { join, resolve } from 'node:path';

export const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
export const MAC = process.platform === 'darwin';
export const REPO = resolve(process.env.REPO ?? '.');
const CHROME = process.env.CHROME;
export const stats = (a) => { const s = [...a].sort((x, y) => x - y); const q = (p) => s[Math.min(s.length - 1, Math.floor(p * s.length))]; return { n: s.length, p50: +q(.5).toFixed(2), p95: +q(.95).toFixed(2), min: +s[0].toFixed(2), max: +s.at(-1).toFixed(2) }; };
export async function time(n, fn) { const t = []; for (let i = 0; i < n; i++) { const a = performance.now(); await fn(i); t.push(performance.now() - a); } return stats(t); }

const extId = (dir) => [...createHash('sha256').update(dir).digest('hex').slice(0, 32)].map((c) => String.fromCharCode(97 + parseInt(c, 16))).join('');

// Newline-delimited JSON-RPC client over a child's stdio.
export function rpcClient(proc) {
  let buf = []; let id = 1; const pend = new Map(); const c = { bytesIn: 0 };
  proc.stdout.on('data', (d) => {
    c.bytesIn += d.length; let s = 0, i;
    while ((i = d.indexOf(10, s)) >= 0) { buf.push(d.subarray(s, i)); const m = JSON.parse(Buffer.concat(buf).toString()); buf = []; s = i + 1; pend.get(m.id)?.(m); pend.delete(m.id); }
    if (s < d.length) buf.push(d.subarray(s));
  });
  c.request = (method, params = {}) => new Promise((res, rej) => { const n = id++; pend.set(n, (m) => (m.error ? rej(new Error(m.error.message)) : res(m.result))); proc.stdin.write(JSON.stringify({ jsonrpc: '2.0', id: n, method, params }) + '\n'); });
  c.init = () => c.request('initialize', { protocolVersion: '2025-06-18', capabilities: {}, clientInfo: { name: 'bench', version: '0' } });
  c.call = async (name, args = {}) => { const r = await c.request('tools/call', { name, arguments: args }); if (r.isError) throw new Error(`${name}: ${r.content?.[0]?.text}`); return r.structuredContent ?? r; };
  return c;
}

// One flat CDP connection to the browser. Never attach to the service worker: that keeps it alive.
export async function cdp(e) {
  const [p, path] = readFileSync(join(e.profile, 'DevToolsActivePort'), 'utf8').split('\n');
  const ws = new WebSocket(`ws://127.0.0.1:${p}${path}`); await new Promise((r, j) => { ws.onopen = r; ws.onerror = j; });
  let id = 1; const pend = new Map(); const c = { on: () => {} };
  ws.onmessage = (m) => { const d = JSON.parse(m.data); if (d.id) { const [r, j] = pend.get(d.id); pend.delete(d.id); d.error ? j(new Error(d.error.message)) : r(d.result); } else c.on(d); };
  c.send = (method, params = {}, sessionId) => new Promise((r, j) => { pend.set(id, [r, j]); ws.send(JSON.stringify({ id: id++, method, params, sessionId })); });
  c.page = async (url) => { const { targetId } = await c.send('Target.createTarget', { url, background: true }); const { sessionId } = await c.send('Target.attachToTarget', { targetId, flatten: true }); return { targetId, sessionId, send: (m, q) => c.send(m, q, sessionId), eval: async (x) => { const r = await c.send('Runtime.evaluate', { expression: x, awaitPromise: true, returnByValue: true }, sessionId); if (r.exceptionDetails) throw new Error(JSON.stringify(r.exceptionDetails).slice(0, 300)); return r.result.value; } }; };
  c.close = () => ws.close();
  return c;
}
// CPU time of the browser and all its processes, with children that already ended.
export const cpuMs = (e) => {
  const rows = execSync('cat /proc/[0-9]*/stat 2>/dev/null || true').toString().trim().split('\n').map((l) => { const f = l.slice(l.lastIndexOf(')') + 2).split(' '); return { pid: parseInt(l), ppid: +f[1], t: +f[11] + +f[12] + +f[13] + +f[14] }; });
  const mine = new Set([e.chrome.pid]); for (let n = 0; n !== mine.size;) { n = mine.size; for (const x of rows) if (mine.has(x.ppid)) mine.add(x.pid); }
  return rows.filter((x) => mine.has(x.pid)).reduce((a, x) => a + x.t * 10, 0);
};
export async function start({ repo = REPO, config = {}, chromeArgs = [], urls = ['about:blank'], display = true, host, wait = true } = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'fub-'));
  // On macOS browsers ignore $HOME, so use only a throwaway account there, such as a CI runner.
  if (MAC && !process.env.CI) throw new Error('macOS: run only on a throwaway machine');
  if (MAC) rmSync(join(homedir(), '.freeuse/run'), { recursive: true, force: true });
  const home = MAC ? homedir() : join(dir, 'h'); const profile = join(dir, 'p');
  const bin = join(repo, '.build/open-browser-use'); const ext = join(repo, 'engines/browser/apps/chrome-extension');
  if (!existsSync(bin)) throw new Error(`build first: ${bin}`);
  mkdirSync(home, { recursive: true }); mkdirSync(join(profile, 'NativeMessagingHosts'), { recursive: true });
  const manifest = JSON.stringify({ name: 'dev.fezco.freeuse', description: 'bench', path: host ?? bin, type: 'stdio', allowed_origins: [`chrome-extension://${extId(ext)}/`] });
  const manifests = [];
  // Brave ignores --user-data-dir for hosts and reads its fixed folder, here inside the private HOME.
  for (const d of [profile, join(home, MAC ? 'Library/Application Support/Google/Chrome' : '.config/BraveSoftware/Brave-Browser')]) { mkdirSync(join(d, 'NativeMessagingHosts'), { recursive: true }); const f = join(d, 'NativeMessagingHosts/dev.fezco.freeuse.json'); manifests.push(f); writeFileSync(f, manifest); }
  const token = randomBytes(24).toString('hex'); const port = 20000 + Math.floor(Math.random() * 20000);
  writeFileSync(join(dir, 'token'), token, { mode: 0o600 });
  const cfg = join(dir, 'config.json');
  writeFileSync(cfg, JSON.stringify({ apps: { engine: 'off' }, tabs: { engine: 'open-browser-use', browser: 'brave' }, host: '127.0.0.1', port, tokenFile: join(dir, 'token'), ...config }));
  const env = { ...process.env, HOME: home, XDG_CONFIG_HOME: join(home, '.config') };
  const procs = [];
  process.on('exit', () => { for (const p of procs) { try { p.detached ? process.kill(-p.pid, 'SIGKILL') : p.kill('SIGKILL'); } catch {} } });
  process.on('uncaughtException', (x) => { console.error(String(x.stack)); process.exit(1); });
  for (const s of ['SIGTERM', 'SIGINT']) process.once(s, () => process.exit(1));
  if (display && !MAC) {
    const n = 200 + Math.floor(Math.random() * 700); env.DISPLAY = `:${n}`;
    procs.push(spawn('Xvfb', [env.DISPLAY, '-screen', '0', '1280x900x24', '-nolisten', 'tcp'], { stdio: 'ignore' })); await sleep(600);
    if (process.env.WM) { procs.push(spawn(process.env.WM, [], { env, stdio: 'ignore' })); await sleep(500); }
  }
  const chrome = spawn(CHROME, ['--remote-debugging-port=0', `--user-data-dir=${profile}`, `--disable-extensions-except=${ext}`, `--load-extension=${ext}`, '--no-first-run', '--no-default-browser-check', '--no-sandbox', '--silent-debugger-extension-api', '--password-store=basic', '--use-mock-keychain', '--disable-features=DisableLoadExtensionCommandLineSwitch', '--window-size=1280,900', ...(display ? [] : ['--headless=new']), ...chromeArgs, ...urls], { env, stdio: ['ignore', 'ignore', process.env.CHROME_LOG ? 'inherit' : 'ignore'], detached: true });
  chrome.detached = true; procs.push(chrome);
  const run = join(home, '.freeuse/run');
  for (let i = 0; !existsSync(wait ? join(run, 'active.json') : join(profile, 'DevToolsActivePort')); i++) { if (i > 1200) throw new Error('native host did not start'); await sleep(50); }
  const freeuse = (args, stderr = 'ignore') => { const p = spawn(process.execPath, [join(repo, 'bin/freeuse.mjs'), ...args, '--config', cfg], { env, stdio: ['pipe', 'pipe', process.env.LOG ? 'inherit' : stderr] }); procs.push(p); return p; };
  const e = {
    dir, home, profile, env, cfg, port, token, chrome, bin, ext, run, freeuse, manifests, extId: extId(ext),
    async mcp() { const p = freeuse(['mcp']); const c = rpcClient(p); c.proc = p; await c.init(); return c; },
    direct(args = []) { const p = spawn(bin, ['mcp', ...args], { env, stdio: ['pipe', 'pipe', 'inherit'] }); procs.push(p); const c = rpcClient(p); c.proc = p; return c; },
    async stop() { for (const p of procs.reverse()) { try { p === chrome ? process.kill(-p.pid, 'SIGKILL') : p.kill('SIGKILL'); } catch {} } await sleep(400); rmSync(dir, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 }); },
  };
  return e;
}

// Local pages. routes: path -> (req, res) or html string
export async function pages(routes) {
  const s = createServer((q, r) => { const h = routes[new URL(q.url, 'http://x').pathname]; if (!h) { r.writeHead(404); return r.end(); } if (typeof h === 'function') return h(q, r); r.writeHead(200, { 'content-type': 'text/html' }); r.end(h); });
  await new Promise((r) => s.listen(0, '127.0.0.1', r));
  return { url: `http://127.0.0.1:${s.address().port}`, close: () => { s.closeAllConnections(); s.close(); } };
}
export const words = (n, seed = 7) => { let x = seed; const v = 'the of agent browser window market report value status account invoice project update review session search result content header customer payment shipping weather engine network latency memory design'.split(' '); const o = []; for (let i = 0; i < n; i++) { x = (x * 1103515245 + 12345) & 0x7fffffff; o.push(v[x % v.length] + (x % 11 === 0 ? x % 1000 : '')); } return o.join(' '); };
