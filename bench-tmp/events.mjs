// Call latency and CPU while the page emits CDP events. Variants: repo as is / extension that does not forward events.
// usage: node events.mjs REPO_A REPO_B [calls=60] [reps=2]
import { start, pages, sleep, time } from './env.mjs'; import { cpu, tree, hwm } from './proc.mjs';
const [A, B] = process.argv.slice(2, 4); const N = +(process.argv[4] ?? 60), R = +(process.argv[5] ?? 2);
const blob = 'x'.repeat(200);
const web = await pages({
  '/p': '<title>p</title><body>hi',
  '/tiny': (q, r) => { r.writeHead(200, { 'content-type': 'text/plain', 'cache-control': 'no-store' }); r.end('ok'); },
});
const loads = {
  'no events (Page.enable only)': [['Page.enable'], '0'],
  'console 200/s': [['Runtime.enable'], `setInterval(()=>{for(let i=0;i<4;i++)console.log('${blob}',i)},20)`],
  'console 2000/s': [['Runtime.enable'], `setInterval(()=>{for(let i=0;i<40;i++)console.log('${blob}',i)},20)`],
  'network 100 req/s': [['Network.enable'], `setInterval(()=>fetch('/tiny?'+Math.random()),10)`],
  'network 400 req/s': [['Network.enable'], `setInterval(()=>{for(let i=0;i<4;i++)fetch('/tiny?'+Math.random())},10)`],
};
for (const [name, [enable, js]] of Object.entries(loads)) for (let r = 0; r < R; r++) for (const [v, repo] of r % 2 ? [['drop', B], ['now', A]] : [['now', A], ['drop', B]]) {
  const e = await start({ repo, config: { autoFocusEmulation: true } });
  try {
    const c = await e.mcp(); const id = (await c.call('open_tab', { url: web.url + '/p' })).result.tab.id; await c.call('wait_load', {});
    for (const m of enable) await c.call('cdp', { tab_id: id, method: m });
    await c.call('cdp', { tab_id: id, method: 'Runtime.evaluate', params: { expression: `${js};1` } }); await sleep(3000);
    const p = cpu(e.chrome.pid, 5000); await p.then((x) => (e.cpu = x));
    const ping = await time(N, () => c.call('ping')); const ev = await time(N, () => c.call('cdp', { tab_id: id, method: 'Runtime.evaluate', params: { expression: '1+1', returnByValue: true } }));
    const h = tree(e.chrome.pid).find((x) => x.type === 'host');
    console.log(name.padEnd(30), v.padEnd(5), 'ping p50', ping.p50, 'p95', ping.p95, '| eval p50', ev.p50, 'p95', ev.p95, 'max', ev.max, '| cpu% ext', e.cpu.extension, 'host', e.cpu.host, 'total', e.cpu.total, '| host rss MB', hwm(h?.pid)?.rss.toFixed(0));
  } catch (x) { console.log(name, v, 'FAILED', x.message); } finally { await e.stop(); }
}
web.close(); process.exit(0);
