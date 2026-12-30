// (a) one local client that stops reading its socket while a page emits events; (b) request > 1 MB to the extension; what other sessions see.
import { start, pages, sleep, time } from './env.mjs'; import { tree, hwm } from './proc.mjs';
import { connect } from 'node:net'; import { readFileSync, existsSync } from 'node:fs'; import { join } from 'node:path';
const web = await pages({ '/p': '<title>p</title><body>hi' });
const tried = async (fn) => { const t = performance.now(); try { const r = await fn(); return `ok ${(performance.now() - t).toFixed(0)} ms ${JSON.stringify(r).slice(0, 80)}`; } catch (x) { return `FAIL ${(performance.now() - t).toFixed(0)} ms ${x.message.slice(0, 120)}`; } };
{
  const e = await start({ config: { autoFocusEmulation: true } });
  try {
    const c = await e.mcp(), other = await e.mcp(); const id = (await c.call('open_tab', { url: web.url + '/p' })).result.tab.id;
    await c.call('cdp', { tab_id: id, method: 'Runtime.enable' }); await c.call('cdp', { tab_id: id, method: 'Runtime.evaluate', params: { expression: `setInterval(()=>console.log('${'x'.repeat(200)}'),10);1` } });
    console.log('a. before: other session ping', await tried(() => other.call('ping')));
    const s = connect(JSON.parse(readFileSync(join(e.run, 'active.json'))).socketPath); s.on('error', () => {}); await sleep(200); s.pause();
    for (const w of [5, 10, 15, 20, 25, 30]) { await sleep(5000); console.log(`a. ${w} s after one client stopped reading (100 events/s): other session ping`, await tried(() => other.call('ping'))); }
    s.destroy(); await sleep(1500); console.log('a. after that client goes away', await tried(() => other.call('ping')));
  } finally { await e.stop(); }
}
{
  const e = await start();
  try {
    const c = await e.mcp(), other = await e.mcp(); const id = (await c.call('open_tab', { url: web.url + '/p' })).result.tab.id;
    for (const kb of [900, 1100]) {
      const h0 = tree(e.chrome.pid).find((p) => p.type === 'host')?.pid;
      console.log(`b. cdp Runtime.evaluate with a ${kb} KB expression`, await tried(() => c.call('cdp', { tab_id: id, method: 'Runtime.evaluate', params: { expression: `'${'x'.repeat(kb * 1000)}'.length`, returnByValue: true } })));
      for (let i = 0; i < 14; i++) { const r = await tried(() => other.call('ping')); if (!r.startsWith('ok') || i < 1) console.log(`   other session ping +${i} s`, r); if (r.startsWith('ok') && i) { console.log(`   other session ok at +${i} s`, r); break; } await sleep(1000); }
      console.log('   host pid', h0, '->', tree(e.chrome.pid).find((p) => p.type === 'host')?.pid);
      console.log('   same tab still usable:', await tried(() => c.call('cdp', { tab_id: id, method: 'Runtime.evaluate', params: { expression: '1' } })));
    }
  } finally { await e.stop(); }
}
web.close(); process.exit(0);
