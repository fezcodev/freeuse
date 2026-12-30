// What leftover idle tabs cost another agent, and what the prototype slows down. Run under taskset -c 0,1 for a 2-core machine.
import { start, pages, sleep, time } from './env.mjs'; import { cpu } from './proc.mjs';
const [now, proto, reps] = process.argv.slice(2);
const web = await pages({
  '/p': '<title>p</title>' + '<p>hello</p>'.repeat(500),
  // page work the agent starts and leaves: a timer chain and a slow download (20 KB every 200 ms for 60 s)
  '/job': `<title>job</title><script>window.steps=0;(function s(){if(++steps<6000)setTimeout(s,10);else window.stepsDone=performance.now()})();fetch('/slow').then(r=>r.arrayBuffer()).then(()=>window.slowDone=performance.now())</script>`,
  '/slow': (q, r) => { r.writeHead(200); let i = 0; const t = setInterval(() => { r.write(Buffer.alloc(20000)); if (++i === 300) { clearInterval(t); r.end(); } }, 200); r.on('close', () => clearInterval(t)); },
});
const ev = async (c, x) => (await c.call('cdp', { method: 'Runtime.evaluate', params: { expression: x, returnByValue: true } })).result.result.value;
for (let r = 0; r < +reps; r++) for (const [v, repo] of r % 2 ? [['proto', proto], ['now', now]] : [['now', now], ['proto', proto]]) {
  const e = await start({ repo, config: { autoFocusEmulation: true } });
  try {
    for (const u of ['https://www.cnn.com', 'https://www.cnn.com/world', 'https://www.amazon.com']) { const c = await e.mcp(); await c.call('open_tab', { url: u }); await c.call('wait_load', {}).catch(() => {}); c.proc.kill('SIGKILL'); }
    await sleep(60000); const x = await cpu(e.chrome.pid, 10000); const b = await e.mcp();
    const o = await time(10, async () => { await b.call('open_tab', { url: web.url + '/p' }); await b.call('wait_load', {}); }); const q = await time(100, () => ev(b, '1'));
    console.log(`3 tabs left by dead agents, ${v}: cpu ${x.total}% | other agent: open+load p50 ${o.p50} p95 ${o.p95} | evaluate p50 ${q.p50} p95 ${q.p95} ms`);
  } catch (x) { console.log(v, x.message); } finally { await e.stop(); }
}
if (process.argv[5]) for (const [v, repo] of [['now', now], ['proto', proto]]) {
  const e = await start({ repo, config: { autoFocusEmulation: true } });
  try { const c = await e.mcp(); await c.call('open_tab', { url: web.url + '/job' }); await sleep(100000); console.log(`page work left alone 100 s, ${v}:`, await ev(c, 'JSON.stringify({timerSteps:steps,stepsDoneMs:window.stepsDone|0,slowDownloadDoneMs:window.slowDone|0})')); } finally { await e.stop(); }
}
web.close(); process.exit(0);
