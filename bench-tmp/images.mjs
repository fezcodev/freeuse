// Are background screenshots right? Saves the same shots from a background tab and a front tab. Env: REPO, CHROME, OUT.
import { start, pages, words, sleep } from './env.mjs'; import { mkdirSync, writeFileSync } from 'node:fs'; import net from 'node:net';
const O = process.env.OUT; mkdirSync(O, { recursive: true });
const web = await pages({ '/': `<!doctype html><meta name=viewport content="width=device-width"><title>t</title><style>body{margin:0;font:16px sans-serif}div{padding:12px}</style>${Array.from({ length: 80 }, (_, i) => `<div style="background:hsl(${i * 25},80%,75%)">${i} ${words(25, i + 1)}</div>`).join('')}` });
const e = await start({ config: { autoFocusEmulation: true } });
try { const c = await e.mcp();
  for (const front of [false, true]) {
    const t = (await c.call('open_tab', { url: web.url })).result.tab.id; await c.call('wait_load'); const cdp = async (m, p = {}) => { const r = await c.call('cdp', { method: m, params: p, tab_id: t }); if (r.error) throw new Error(r.error.message); return r.result; };
    if (front) { await cdp('Page.bringToFront'); await sleep(600); }
    const shot = async (n, p) => { const a = performance.now(); try { const r = await cdp('Page.captureScreenshot', p); writeFileSync(`${O}/${front ? 'front' : 'back'}-${n}.${p.format ?? 'png'}`, Buffer.from(r.data, 'base64')); console.log(front ? 'front' : 'back', n, Math.round(performance.now() - a), 'ms'); } catch (x) { console.log(front ? 'front' : 'back', n, 'FAILED', x.message.slice(0, 60)); } };
    await shot('plain', {}); await shot('jpeg-after-png', { format: 'jpeg', quality: 60 }); await shot('png-after-jpeg', {});
    await shot('clip', { clip: { x: 100, y: 200, width: 400, height: 300, scale: 1 } }); await shot('beyond', { captureBeyondViewport: true, clip: { x: 0, y: 0, width: 800, height: 2500, scale: 1 } });
    await cdp('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, mobile: true, deviceScaleFactor: 2 }); await shot('phone', {}); await cdp('Emulation.clearDeviceMetricsOverride'); await sleep(300); await shot('after-clear', {});
    if (!front) { const show = async (n, m, p) => { try { await cdp(m, p); console.log(n, 'ok'); } catch (x) { console.log(n, x.message); } }; await show('client startScreencast during hold', 'Page.startScreencast', { format: 'jpeg', maxWidth: 200, maxHeight: 200 }); await shot('during-client-cast', {}); await sleep(900); await show('second client start (must say already active)', 'Page.startScreencast', {}); await show('client stop', 'Page.stopScreencast'); await shot('after-client-cast', {}); }
  } } finally { await e.stop(); web.close(); } process.exit(0);
