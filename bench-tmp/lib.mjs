import { readFileSync } from 'node:fs'; import { pages } from './env.mjs';
export const median = (x) => { const s = [...x].sort((p, q) => p - q); return s[s.length >> 1]; };
export const MOVE = { method: 'Input.dispatchMouseEvent', params: { type: 'mouseMoved', x: 100, y: 100 } };
export const ev = async (c, tab_id, expression, more = {}) => { const r = await c.call('cdp', { tab_id, method: 'Runtime.evaluate', params: { expression, returnByValue: true, awaitPromise: true, ...more } }); const x = r.result; if (x.exceptionDetails) throw new Error(x.exceptionDetails.exception?.description ?? x.exceptionDetails.text); return x.result.value; };
export const ms = async (fn) => { const t = performance.now(); try { await fn(); return performance.now() - t; } catch (e) { return NaN; } };
// Looks at pages without FreeUse, so that looking does not count as use. Needs --remote-debugging-port=0.
export async function outside(e) {
  const [port, path] = readFileSync(e.profile + '/DevToolsActivePort', 'utf8').split('\n'); const ws = new WebSocket(`ws://127.0.0.1:${port}${path}`); await new Promise((r) => (ws.onopen = r));
  let id = 0; const wait = new Map(), sessions = new Map(); ws.onmessage = (m) => { const x = JSON.parse(m.data); wait.get(x.id)?.(x); wait.delete(x.id); };
  const send = (method, params = {}, sessionId) => new Promise((r) => { wait.set(++id, r); ws.send(JSON.stringify({ id, method, params, sessionId })); });
  const targets = async () => (await send('Target.getTargets')).result.targetInfos;
  const target = async (part) => (await targets()).find((t) => t.url.includes(part) && ['page', 'service_worker'].includes(t.type));
  const see = async (part, expression = 'document.visibilityState+(document.hasFocus()?" focused":" unfocused")') => { const t = await target(part); if (!sessions.has(t.targetId)) sessions.set(t.targetId, (await send('Target.attachToTarget', { targetId: t.targetId, flatten: true })).result.sessionId); const r = await send('Runtime.evaluate', { expression, returnByValue: true, awaitPromise: true }, sessions.get(t.targetId)); return r.result?.result?.value ?? JSON.stringify(r); };
  return { send, targets, target, see };
}
const log = `<script>window.L=[];const T0=Date.now();const l=(x)=>L.push(((Date.now()-T0)/1000).toFixed(0)+'s '+x);document.addEventListener('visibilitychange',()=>l(document.visibilityState));addEventListener('blur',()=>l('window blur'));addEventListener('focus',()=>l('window focus'));</script>`;
const row = '<p>row lorem ipsum dolor sit amet</p>'.repeat(200);
export const hits = {};
export const site = () => pages({
  '/quiet': `<title>quiet</title>${log}${row}`,
  '/anim': `<title>anim</title>${log}<style>@keyframes r{to{transform:rotate(360deg)}}.s{width:40px;height:40px;border:4px solid #ccc;border-top-color:#06f;border-radius:50%;animation:r 1s linear infinite}</style><div class=s></div><canvas id=c width=800 height=300></canvas><div id=t></div>${row}<script>window.f=0;const x=c.getContext('2d');(function d(){f++;x.clearRect(0,0,800,300);x.beginPath();for(let i=0;i<800;i++)x.lineTo(i,150+100*Math.sin(i/30+f/20));x.stroke();requestAnimationFrame(d)})();setInterval(()=>{t.textContent=Date.now()},250)</script>`,
  '/form': `<title>form</title>${log}<form><input id=name required><span id=err></span><textarea id=msg></textarea><input id=menuinput><ul id=menu hidden><li id=opt>choice</ul></form><script>name_=document.getElementById('name');name_.onblur=()=>{l('field blur');err.textContent=name_.value.length<10?'too short':''};name_.onchange=()=>l('field change');menuinput.onfocus=()=>{menu.hidden=false;l('menu opens')};menuinput.onblur=()=>{menu.hidden=true;l('menu closes on blur')}</script>`,
  '/video': `<title>video</title>${log}<video id=v loop src="/clip.mp4"></video><video id=m loop muted src="/clip.mp4"></video><script>for(const [n,e] of [['sound',v],['muted',m]])for(const k of ['pause','playing','waiting'])e.addEventListener(k,()=>l(n+' '+k));window.played={sound:0,muted:0};for(const [n,e] of [['sound',v],['muted',m]]){let p=0;setInterval(()=>{const d=e.currentTime-p;p=e.currentTime;if(d>0)played[n]+=d},200)}</script>`,
  '/clip.mp4': (q, r) => { const b = readFileSync(process.env.CLIP); const m = /bytes=(\d+)-(\d*)/.exec(q.headers.range ?? ''); if (!m) { r.writeHead(200, { 'content-type': 'video/mp4', 'accept-ranges': 'bytes', 'content-length': b.length }); return r.end(b); } const a = +m[1], z = m[2] ? +m[2] : b.length - 1; r.writeHead(206, { 'content-type': 'video/mp4', 'accept-ranges': 'bytes', 'content-range': `bytes ${a}-${z}/${b.length}`, 'content-length': z - a + 1 }); r.end(b.subarray(a, z + 1)); },
  // TanStack Query with its defaults, the common "load again when the user comes back".
  '/data': `<title>data</title>${log}<input id=draft><div id=out></div><script type=module>import{QueryClient,QueryObserver}from'https://esm.sh/@tanstack/query-core@5';const c=new QueryClient();c.mount();new QueryObserver(c,{queryKey:['a'],queryFn:()=>fetch('/api').then(r=>r.text())}).subscribe(r=>{if(r.data)out.textContent=r.data});window.ready=1</script>`,
  '/api': (q, r) => { hits.api = (hits.api ?? 0) + 1; r.end('data ' + hits.api); },
  // Signs out after 100 s without a sign of life. The page sends one every 20 s.
  '/login': `<title>login</title>${log}<script>window.state='signed in';setInterval(async()=>{const s=await (await fetch('/alive')).text();if(s!==state)l(s);state=s},20000)</script>`,
  '/alive': (q, r) => { const now = Date.now(); (hits.alive ??= []).push(now); if (hits.last && now - hits.last > 100000) hits.out = true; hits.last = now; r.end(hits.out ? 'signed out' : 'signed in'); },
  '/job': `<title>job</title>${log}<script>window.steps=0;window.frames_=0;(function s(){if(++steps<6000)setTimeout(s,10);else window.stepsDone=performance.now()})();(function a(){frames_++;requestAnimationFrame(a)})();fetch('/slow').then(r=>r.arrayBuffer()).then(b=>{window.slowDone=performance.now();window.slowBytes=b.byteLength});window.ws=0;const w=new EventSource('/events');w.onmessage=()=>ws++</script>`,
  '/slow': (q, r) => { r.writeHead(200); let i = 0; const t = setInterval(() => { r.write(Buffer.alloc(20000)); if (++i === 300) { clearInterval(t); r.end(); } }, 200); r.on('close', () => clearInterval(t)); },
  '/events': (q, r) => { r.writeHead(200, { 'content-type': 'text/event-stream' }); const t = setInterval(() => r.write('data: x\n\n'), 500); r.on('close', () => clearInterval(t)); },
});
export const open = async (c, url) => { const id = (await c.call('open_tab', { url })).result.tab.id; await c.call('wait_load', {}).catch(() => {}); return id; };
