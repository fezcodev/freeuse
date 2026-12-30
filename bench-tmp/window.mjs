import { start, pages, sleep } from './env.mjs'; import { execFileSync } from 'node:child_process';
const web = await pages({ '/': '<title>agent tab</title><body style="height:4000px">agent', '/user': '<title>user tab</title><body style="background:#cde"><h1>User tab</h1><script>window.lost=0;addEventListener("blur",()=>lost++);document.addEventListener("visibilitychange",()=>lost++)</script>' });
const e = await start({ config: { autoFocusEmulation: true }, urls: [web.url + '/user'] });
const grab = (f) => process.platform === 'darwin' ? execFileSync('screencapture', ['-x', `${process.env.OUT}-${f}.png`]) : execFileSync('ffmpeg', ['-y', '-loglevel', 'error', '-f', 'x11grab', '-video_size', '1280x900', '-i', e.env.DISPLAY, '-frames:v', '1', `${process.env.OUT}-${f}.png`], { env: e.env });
try { const c = await e.mcp(); await c.call('open_tab', { url: web.url }); await c.call('wait_load'); await sleep(2500); grab('idle');
  let go = true; const loop = (async () => { let i = 0; while (go) await c.call('cdp', { method: 'Input.dispatchMouseEvent', params: { type: 'mouseMoved', x: 50 + (i++ % 200), y: 90 } }); })(); await sleep(1500); grab('hold'); go = false; await loop;
  const d = e.direct(['--session-id', 'x']); await d.init(); const u = (await d.call('user_tabs')).result.find((t) => t.title === 'user tab'); await d.call('claim_tab', { tab_id: u.id }); console.log('user tab blur/visibility events:', (await d.call('cdp', { method: 'Runtime.evaluate', params: { expression: 'lost' } })).result.result.value);
} finally { await e.stop(); web.close(); } process.exit(0);
