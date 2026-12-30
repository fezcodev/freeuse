// What common pages do when their agent leaves them for a while and comes back.  usage: node behave.mjs REPO label on|off waitSeconds
import { start, sleep } from './env.mjs'; import { MOVE, ev, hits, open, outside, site } from './lib.mjs';
const [repo, label, setting, wait] = process.argv.slice(2); const web = await site();
const e = await start({ repo, config: { autoFocusEmulation: setting === 'on' }, chromeArgs: ['--remote-debugging-port=0'] });
const say = (k, x) => console.log(`${label.padEnd(6)} ${k.padEnd(9)} ${typeof x === 'string' ? x : JSON.stringify(x)}`);
try {
  const c = await e.mcp(); const o = await outside(e); const start1 = async (u) => { const i = await open(c, u); if (setting === 'off') await c.call('cdp', { tab_id: i, ...MOVE }); return i; }; const id = {}; for (const p of ['form', 'video', 'data', 'login', 'job']) id[p] = await start1(`${web.url}/${p}`);
  const key = (tab_id, text) => c.call('cdp', { tab_id, method: 'Input.insertText', params: { text } });
  await ev(c, id.form, `name_.focus()`); await key(id.form, 'half fil'); await ev(c, id.form, `msg.value='kept'`);
  const menu = await start1( `${web.url}/form?menu`); await ev(c, menu, 'menuinput.focus()');
  await ev(c, id.data, `draft.focus()`); await key(id.data, 'draft');
  await ev(c, id.video, 'Promise.all([v.play(),m.play()]).then(()=>1)', { userGesture: true });
  await sleep(+wait * 1000); const api = hits.api;
  say('at rest', await o.see('/form') + ', login ' + await o.see('/login')); say('login', { state: await o.see('/login', 'state'), signs: hits.alive.length, longestGapS: Math.round(Math.max(...hits.alive.slice(1).map((t, i) => t - hits.alive[i])) / 1000) });
  say('job', await o.see('/job', 'JSON.stringify({ageS:Math.round(performance.now()/1000),timerSteps:steps,frames:frames_,serverEvents:ws,downloadDoneS:Math.round((window.slowDone??0)/1000),downloadBytes:window.slowBytes})')); say('video', await o.see('/video', 'JSON.stringify({played:Object.fromEntries(Object.entries(played).map(([k,x])=>[k,Math.round(x)])),paused:[v.paused,m.paused],log:L})'));
  await key(id.form, 'led in'); await sleep(300); say('form', await ev(c, id.form, 'JSON.stringify({value:name_.value,msg:msg.value,active:document.activeElement.id,error:err.textContent,log:L})')); say('menu', await ev(c, menu, 'JSON.stringify({open:!menu.hidden,active:document.activeElement.id,log:L})'));
  await key(id.data, ' more'); await sleep(1500); say('data', await ev(c, id.data, 'JSON.stringify({draft:draft.value,shown:out.textContent,log:L})') + ` requests while away ${api}, after coming back ${hits.api}`);
  say('video', 'after coming back ' + await ev(c, id.video, 'JSON.stringify({paused:[v.paused,m.paused],log:L.slice(-6)})'));
} catch (x) { say('ERROR', x.stack); } finally { await e.stop(); web.close(); } process.exit(0);
