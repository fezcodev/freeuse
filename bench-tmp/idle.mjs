// CPU of the whole browser while one agent tab is idle, then the first commands after the pause. Fresh browser per run, builds alternate.
// usage: node idle.mjs BASE FIX reps on|off waitSeconds page...   "off": default install, the agent sent one mouse move
import { start, sleep } from './env.mjs'; import { cpu } from './proc.mjs'; import { loadavg } from 'node:os'; import { MOVE, ev, median, ms, open, site } from './lib.mjs';
const [base, fix, reps, setting, wait, ...pages] = process.argv.slice(2); const web = await site(); const f = (a, d = 0) => `${median(a).toFixed(d)} [${a.map((x) => x.toFixed(d)).join(' ')}]`;
for (const page of pages) {
  const out = { before: {}, after: {} }; const add = (v, k, x) => (out[v][k] ??= []).push(x);
  for (let r = 0; r < +reps; r++) for (const v of r % 2 ? ['after', 'before'] : ['before', 'after']) {
    const e = await start({ repo: v === 'before' ? base : fix, config: { autoFocusEmulation: setting === 'on' } });
    try {
      const c = await e.mcp(); const id = await open(c, page.startsWith('http') ? page : `${web.url}/${page}`);
      if (setting === 'off') await c.call('cdp', { tab_id: id, ...MOVE });
      await sleep(+wait * 1000); add(v, 'load', loadavg()[0]); const u = await cpu(e.chrome.pid, 15000); add(v, 'cpu', u.total);
      add(v, 'move1', await ms(() => c.call('cdp', { tab_id: id, ...MOVE }))); add(v, 'move2', await ms(() => c.call('cdp', { tab_id: id, method: MOVE.method, params: { ...MOVE.params, x: 140 } })));
      add(v, 'shot', await ms(() => c.call('cdp', { tab_id: id, method: 'Page.captureScreenshot', params: {} }))); add(v, 'eval', await ms(() => ev(c, id, '1')));
      out[v].state = await ev(c, id, 'document.visibilityState+" focus="+document.hasFocus()'); if (!page.startsWith('http')) out[v].log = await ev(c, id, 'L.join(", ")');
    } catch (x) { console.log(v, page, x.message); } finally { await e.stop(); }
  }
  for (const v of ['before', 'after']) { const o = out[v]; if (o.cpu) console.log(`setting ${setting} ${page.padEnd(20)} ${v.padEnd(6)} CPU % ${f(o.cpu, 1)} | first move ms ${f(o.move1)} | second ${f(o.move2)} | screenshot ${f(o.shot)} | evaluate ${f(o.eval, 1)} | ${o.state} | load ${o.load.map((x) => x.toFixed(1)).join(' ')} | page log: ${o.log ?? ''}`); }
}
web.close(); process.exit(0);
