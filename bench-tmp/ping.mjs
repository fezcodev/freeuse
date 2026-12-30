import { httpClient } from './http.mjs'; import { readFileSync } from 'node:fs';
const token = readFileSync(new URL('./token', import.meta.url), 'utf8').trim(); const c = httpClient(`http://${process.argv[2]}:${process.argv[3]}`, token); await c.init(); await c.raw('ping', {});
let on = true; process.stdin.on('end', () => on = false).resume(); console.log('go'); const a = [];
while (on) { const t = performance.now(); await c.raw('ping', {}); a.push(performance.now() - t); await new Promise(r => setTimeout(r, 5)); }
await c.close(); console.log(JSON.stringify(a)); process.exit(0);
