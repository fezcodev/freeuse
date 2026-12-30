// Peak memory per process and bytes to the client for one big result (page text of N MB via cdp Runtime.evaluate).
import { start, pages, sleep } from './env.mjs'; import { tree, hwm, resetHwm } from './proc.mjs';
const web = await pages({ '/p': '<title>p</title><body>hi' }); const e = await start();
try {
  const c = await e.mcp(); const id = (await c.call('open_tab', { url: web.url + '/p' })).result.tab.id;
  const procs = () => [...tree(e.chrome.pid).filter((p) => p.type === 'host' || p.type === 'extension'), ...tree(c.proc.pid)];
  const show = async (l) => { const o = {}; for (const p of procs()) { const h = hwm(p.pid); if (h) o[p.type] = `${Math.max(+(o[p.type]?.split('/')[1] ?? 0) && 0, h.rss).toFixed(0)}/${h.hwm.toFixed(0)}`; } console.log(l.padEnd(34), 'rss/peak MB', JSON.stringify(o)); };
  await show('idle');
  for (const mb of [1, 5, 20, 30]) for (const kind of ['ascii', 'quotes']) {
    for (const p of procs()) await resetHwm(p.pid); const b0 = c.bytesIn, t = performance.now(); let err = '';
    try { await c.call('cdp', { tab_id: id, method: 'Runtime.evaluate', timeout_ms: 20000, params: { expression: `(${kind === 'ascii' ? "'a'" : `'"'`}).repeat(${mb}*1e6)`, returnByValue: true } }); } catch (x) { err = x.message.slice(0, 80); }
    await show(`${mb} MB ${kind} ${(performance.now() - t).toFixed(0)} ms, ${((c.bytesIn - b0) / 1e6).toFixed(1)} MB to client ${err}`);
  }
  await sleep(20000); await show('20 s later');
} catch (x) { console.log(x); } finally { await e.stop(); web.close(); }
process.exit(0);
