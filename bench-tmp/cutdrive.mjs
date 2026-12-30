// Silences the link for 5 s in the middle of a result; then kills the server in the middle of one.
import { spawn, execFileSync, execSync } from 'node:child_process';
const sleep = (ms) => new Promise(r => setTimeout(r, ms)); const link = (s) => execSync(`sudo ip netns exec fus tc qdisc replace dev fuss root netem ${s} limit 20000`);
const call = async (port, act) => { const p = spawn(process.execPath, [new URL('./cut.mjs', import.meta.url).pathname, port]); let o = ''; p.stdout.on('data', x => o += x); const end = new Promise(r => p.on('close', r)); await new Promise(r => p.stdout.once('data', r)); await sleep(400); await act(); await end; return o.trim().split('\n').at(-1); };
const V = [['before', '4801'], ['after', '4802']];
for (let i = 0; i < 5; i++) for (const [n, p] of V) { link('delay 80ms rate 500kbit'); console.log('silent 5 s |', n, '|', await call(p, async () => { link('loss 100%'); await sleep(5000); link('delay 80ms rate 500kbit'); })); }
for (const [n, p] of V) { link('delay 80ms rate 100kbit'); console.log('server killed |', n, '|', await call(p, async () => execSync(`sudo pkill -9 -f '[f]reeuse.mjs serve.*${p}.json'; true`))); }
