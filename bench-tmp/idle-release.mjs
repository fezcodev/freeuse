// Before/after of the idle release prototype. Fresh browser per run, variants alternate.
// CPU of the whole browser 60-75 s after the agent's last call; then state and cost of the first call after the pause.
// usage: node idle-release.mjs REPO_NOW REPO_PROTO reps [kill] -- url[,url...] ...
import { start, pages, sleep } from './env.mjs'; import { cpu, tree } from './proc.mjs'; import { loadavg } from 'node:os';
const a = process.argv.slice(2); const sep = a.indexOf('--'); const [now, proto, reps, kill] = a.slice(0, sep);
const web = await pages({ '/quiet': '<title>quiet</title>' + '<p>row</p>'.repeat(300), '/timers': `<title>timers</title><div id=t></div><script>window.n=0;setInterval(()=>{n++;const e=performance.now();while(performance.now()-e<3);t.textContent=n},50)</script>` });
const med = (x) => { const s = [...x].sort((p, q) => p - q); return s[s.length >> 1]; };
for (const set of a.slice(sep + 1)) {
  const urls = set.split(',').map((u) => (/^(timers|quiet)$/.test(u) ? web.url + '/' + u : u)); const out = { now: [], proto: [] }, first = { now: [], proto: [] }, second = { now: [], proto: [] }, state = {}, last = {}, mouse = { now: [], proto: [] }, load = { now: [], proto: [] };
  for (let r = 0; r < +reps; r++) for (const v of r % 2 ? ['proto', 'now'] : ['now', 'proto']) {
    const e = await start({ repo: v === 'now' ? now : proto, config: { autoFocusEmulation: true } });
    try {
      const c = await e.mcp(); const ids = [];
      for (const u of urls) { ids.push((await c.call('open_tab', { url: u })).result.tab.id); await c.call('wait_load', {}).catch(() => {}); }
      if (kill) c.proc.kill('SIGKILL');
      await sleep(60000); load[v].push(loadavg()[0]); const u = await cpu(e.chrome.pid, 15000); out[v].push(u.total); last[v] = u;
      if (!kill) { let m = performance.now(); await c.call('cdp', { tab_id: ids[0], method: 'Input.dispatchMouseEvent', params: { type: 'mouseMoved', x: 100, y: 100 } }); mouse[v].push(performance.now() - m); const q = { tab_id: ids[0], method: 'Runtime.evaluate', params: { expression: 'document.visibilityState+" focus="+document.hasFocus()', returnByValue: true } }; let t = performance.now(); state[v] = (await c.call('cdp', q)).result.result.value; first[v].push(performance.now() - t); t = performance.now(); await c.call('cdp', q); second[v].push(performance.now() - t); }
    } catch (x) { console.log(v, x.message); } finally { await e.stop(); }
  }
  for (const v of ['now', 'proto']) console.log(`${kill ? 'agent killed ' : ''}${set.slice(0, 70).padEnd(46)} ${v.padEnd(5)} cpu ${med(out[v]).toFixed(1)}% [${out[v].map((x) => x.toFixed(1)).join(' ')}]${kill ? '' : ` | after the pause: mouse move ${med(mouse[v]).toFixed(0)} ms [${mouse[v].map((x) => x.toFixed(0)).join(' ')}], evaluate ${med(first[v]).toFixed(0)} ms, next ${med(second[v]).toFixed(0)} ms, ${state[v]}`} | load ${load[v].map((x) => x.toFixed(1)).join(' ')} | last ${JSON.stringify(last[v])}`);
}
web.close(); process.exit(0);
