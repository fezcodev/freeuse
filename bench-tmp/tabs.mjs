// Real Brave: 5 agents over HTTP with the default config, each with its own tab, read it in turn. REPO, NAME
import { start, pages, sleep, stats } from './env.mjs'; import { httpClient } from './http.mjs';
const site = await pages(Object.fromEntries(Array.from({ length: 5 }, (_, i) => [`/${i}`, `<title>page ${i}</title>`]))); const e = await start();
try { e.freeuse(['serve']); const base = `http://127.0.0.1:${e.port}`; for (;;) { try { await fetch(base + '/healthz'); break; } catch { await sleep(50); } }
  const as = []; for (let i = 0; i < 5; i++) { const c = httpClient(base, e.token); await c.init(); as.push({ c, i }); }
  const r = { ok: 0, 'session lost, tab refused': 0, 'session lost, tab still usable': 0, 'could not open a tab': 0 }; const why = new Set();
  const retry = async (a, f) => { try { return [await f(), false]; } catch (x) { if (!/^404/.test(x.message)) throw x; a.c = httpClient(base, e.token); await a.c.init(); return [await f(), true]; } };
  for (const a of as) a.tab = (await retry(a, () => a.c.call('open_tab', { url: `${site.url}/${a.i}` })))[0].result.tab.id;
  await sleep(500); for (let k = 0; k < 4; k++) for (const a of as) { let lost = false; const f = async () => { const x = await a.c.call('cdp', { tab_id: a.tab, method: 'Runtime.evaluate', params: { expression: 'document.title' } }); if (x?.result?.result?.value !== `page ${a.i}`) throw new Error(JSON.stringify(x).slice(0, 200)); };
    try { await f(); r.ok++; } catch (x) { if (/^404/.test(x.message)) { lost = true; a.c = httpClient(base, e.token); await a.c.init(); try { await f(); r['session lost, tab still usable']++; } catch (y) { r['session lost, tab refused']++; why.add(y.message.slice(0, 160)); } } else { r.other = (r.other ?? 0) + 1; why.add(x.message.slice(0, 160)); } } }
  console.log(process.env.NAME, '|', JSON.stringify(r), [...why].join(' / '));
} finally { await e.stop(); site.close(); } process.exit(0);
