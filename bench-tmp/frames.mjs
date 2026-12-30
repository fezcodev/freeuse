// One scenario, one build. Prints JSON of raw ms per operation. Env: REPO, CHROME, SCENARIO, N.
import { start, pages, words, sleep } from './env.mjs';
import { execFileSync, spawn } from 'node:child_process'; import { readFileSync } from 'node:fs';
const sh = (s) => execFileSync('bash', ['-c', s]).toString();
// CPU milliseconds used so far by the browser's process group
const cpuOf = (e) => sh('ps -A -o pgid= -o pid= -o time=').split('\n').map((l) => l.trim().split(/\s+/)).filter((x) => +x[0] === e.chrome.pid).reduce((n, x) => { if (process.platform === 'linux') { try { const f = readFileSync(`/proc/${x[1]}/stat`, 'utf8').split(') ')[1].split(' '); return n + (+f[11] + +f[12]) * 10; } catch { return n; } } return n + x[2].split(':').reduce((a, b) => a * 60 + +b, 0) * 1000; }, 0);
const S = process.env.SCENARIO ?? 'background', N = +(process.env.N ?? 5);
const js = `<script>window.ev={};window.raf=0;(function f(){raf++;requestAnimationFrame(f)})();for(const t of ['mousemove','wheel','touchmove'])addEventListener(t,e=>ev[t]=(ev[t]||0)+1,true)</script>`;
const nojs = js.replace('(function f(){raf++;requestAnimationFrame(f)})();', '');
const body = (n) => `<!doctype html><title>t</title><style>#h{position:fixed;left:200px;top:150px;width:200px;height:80px;background:#0a0}#h:hover{background:#f00}</style><div id=h></div>${Array.from({ length: n }, (_, i) => `<div><p>${words(40, i + 1)}</p></div>`).join('')}`;
const web = await pages({ '/': nojs + body(60), '/huge': nojs + body(8000), '/anim': js + `<style>@keyframes a{to{transform:translateX(500px)}}#a{width:50px;height:50px;background:red;animation:a 1s infinite alternate}</style><div id=a></div>` + body(20),
  '/slow': (q, r) => { r.writeHead(200, { 'content-type': 'text/html' }); r.write(nojs + body(60)); }, '/tiny': '<title>x</title>hi' });
const e = await start({ config: { autoFocusEmulation: S !== 'nofocus' && !process.env.NOFOCUS }, chromeArgs: /^(minimized|covered)/.test(S) ? ['--remote-debugging-port=0'] : [] });
let cover; const out = { scenario: S, ms: {}, err: {} };
try {
  const c = await e.mcp();
  if (S === 'manytabs') for (let i = 0; i < 60; i++) await c.call('open_tab', { url: web.url + '/tiny' });
  const path = { huge: '/huge', slowdevice: '/', slownet: '/slow', anim: '/anim', drop: '/anim' }[S] ?? '/';
  const t = (await c.call('open_tab', { url: web.url + path })).result.tab.id; if (S !== 'slownet') await c.call('wait_load'); else await sleep(800);
  const raw = (method, params = {}) => c.call('cdp', { method, params, tab_id: t });
  const cdp = async (m, p) => { const r = await raw(m, p); if (r.error) throw new Error(r.error.message); return r.result; };
  const ev = async (expression) => (await cdp('Runtime.evaluate', { expression, returnByValue: true })).result.value;
  if (S === 'foreground') { await cdp('Page.bringToFront'); await sleep(500); }
  if (/^(minimized|covered)/.test(S)) {
    if (S.endsWith('front')) { await cdp('Page.bringToFront'); await sleep(500); }
    const [port, path] = readFileSync(e.profile + '/DevToolsActivePort', 'utf8').split('\n'); const ws = new WebSocket(`ws://127.0.0.1:${port}${path}`); await new Promise((r) => (ws.onopen = r));
    const q = (id, method, params) => new Promise((r) => { ws.addEventListener('message', (m) => { const d = JSON.parse(m.data); if (d.id === id) r(d.result ?? d.error); }); ws.send(JSON.stringify({ id, method, params })); });
    const { targetInfos } = await q(1, 'Target.getTargets', {}); const { windowId } = await q(2, 'Browser.getWindowForTarget', { targetId: targetInfos.find((x) => x.type === 'page' && x.url.startsWith(web.url)).targetId });
    if (S.startsWith('minimized')) { const st = async (i) => (await q(i, 'Browser.getWindowBounds', { windowId })).bounds?.windowState; if ((await st(3)) !== 'normal') { await q(4, 'Browser.setWindowBounds', { windowId, bounds: { windowState: 'normal' } }); await sleep(1500); } out.set = await q(5, 'Browser.setWindowBounds', { windowId, bounds: { windowState: 'minimized' } }); await sleep(3000); out.window = await st(6); }
    else { cover = spawn(process.env.COVER, { stdio: ['ignore', 'pipe', 'inherit'] }); await new Promise((r) => cover.stdout.once('data', r)); await sleep(3000); if (process.env.SHOT) sh(`screencapture -x '${process.env.SHOT}-${S}.png'`); }
    // Proof of the state: what a tab without focus emulation sees
    const u = targetInfos.find((x) => x.type === 'page' && x.url === 'about:blank'); if (u) { const { sessionId } = await q(7, 'Target.attachToTarget', { targetId: u.targetId, flatten: true }); const v = new Promise((r) => ws.addEventListener('message', (m) => { const d = JSON.parse(m.data); if (d.id === 8) r(d.result?.result?.value); })); ws.send(JSON.stringify({ id: 8, sessionId, method: 'Runtime.evaluate', params: { expression: 'document.visibilityState' } })); out.userTab = await v; await q(9, 'Target.detachFromTarget', { sessionId }); }
  }
  if (S === 'slowdevice') await cdp('Emulation.setCPUThrottlingRate', { rate: 6 });
  await sleep(1500);
  const T = async (k, n, fn) => { out.ms[k] = []; for (let i = 0; i < n; i++) { const a = performance.now(); try { await fn(i); } catch (x) { out.err[k] = (out.err[k] ?? 0) + 1; } out.ms[k].push(+(performance.now() - a).toFixed(1)); } };
  const M = (type, x, y, o = {}) => cdp('Input.dispatchMouseEvent', { type, x, y, ...o });
  if (S === 'gap') { await T('move after 1.5 s pause', N, async (i) => { await M('mouseMoved', 100 + i * 9, 100); }); for (const _ of Array(N)) { await sleep(1500); } out.ms = {}; const a = []; for (let i = 0; i < N; i++) { await sleep(1500); const s = performance.now(); await M('mouseMoved', 300 + i * 9, 100); a.push(+(performance.now() - s).toFixed(1)); } out.ms['move after 1.5 s pause'] = a; }
  else if (S === 'drop') {
    await T('move', N, (i) => M('mouseMoved', 100 + i * 9, 100));
    const p = cdp('Page.captureScreenshot').catch((x) => x.message.slice(0, 60)); process.kill(JSON.parse(readFileSync(e.run + '/active.json', 'utf8')).pid, 'SIGKILL');
    out.duringKill = await p; const s = performance.now(); for (;;) { try { await ev('1'); break; } catch { await sleep(200); } if (performance.now() - s > 60000) break; } out.reconnectMs = Math.round(performance.now() - s);
    await sleep(3000); const r0 = await ev('raf'); await sleep(3000); out.rafPerSecAfterDrop = ((await ev('raf')) - r0) / 3; await T('move after reconnect', N, (i) => M('mouseMoved', 200 + i * 9, 100));
  } else if (S === 'anim') {
    const cpu = () => cpuOf(e);
    await sleep(2000); let a = cpu(); await sleep(4000); out.cpuIdleBefore = ((cpu() - a) / 40).toFixed(1) + '%';
    await T('move', N, (i) => M('mouseMoved', 100 + i * 9, 100)); await T('screenshot', N, () => cdp('Page.captureScreenshot'));
    await sleep(2500); a = cpu(); const r0 = await ev('raf'); await sleep(4000); out.cpuIdleAfter = ((cpu() - a) / 40).toFixed(1) + '%'; out.rafPerSecAfter = ((await ev('raf')) - r0) / 4;
  } else {
    await T('mouse move', N, (i) => M('mouseMoved', 100 + i * 25, 160 + i * 5));
    await T('click (move, press, release)', N, async (i) => { await M('mouseMoved', 210 + i, 170); await M('mousePressed', 210 + i, 170, { button: 'left', clickCount: 1 }); await M('mouseReleased', 210 + i, 170, { button: 'left', clickCount: 1 }); });
    await T('mouse wheel', N, () => M('mouseWheel', 300, 300, { deltaX: 0, deltaY: 40 }));
    if (S !== 'nofocus') { await T('scroll gesture', N, () => cdp('Input.synthesizeScrollGesture', { x: 300, y: 300, yDistance: -100, speed: 3000 })); }
    await T('screenshot', N, () => cdp('Page.captureScreenshot'));
    await sleep(1500); await T('evaluate', N, () => ev('1'));
    out.ms['evaluate just after a move'] = []; for (let i = 0; i < N; i++) { await M('mouseMoved', 120 + i * 9, 150); const a = performance.now(); await ev('1'); out.ms['evaluate just after a move'].push(+(performance.now() - a).toFixed(1)); }
    if (S === 'foreground') out.focusedWindow = true;
    out.page = await ev('JSON.stringify([ev,Math.round(scrollY),getComputedStyle(h).backgroundColor,document.visibilityState])');
  }
} catch (x) { out.fatal = x.message; } finally { cover?.kill('SIGKILL'); await e.stop(); web.close(); }
console.log(JSON.stringify(out)); process.exit(0);
