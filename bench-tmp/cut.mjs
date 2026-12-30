// One long page text per call; reports time, whether the result is intact, or the error. node cut.mjs PORT
import { httpClient } from './http.mjs'; import { readFileSync } from 'node:fs';
const token = readFileSync(new URL('./token', import.meta.url), 'utf8').trim(); const c = httpClient('http://10.77.0.2:' + process.argv[2], token); await c.init();
const want = JSON.stringify(JSON.parse(readFileSync(process.env.PAYLOADS + '/long-page.json')));
console.log('go'); const t = performance.now();
try { const r = await c.call('cdp', { tab_id: 1, method: 'Runtime.evaluate', params: { expression: 'long-page' } }); console.log((performance.now() - t).toFixed(0), 'ms', JSON.stringify(r.result) === want ? 'intact' : 'DIFFERENT'); }
catch (e) { console.log((performance.now() - t).toFixed(0), 'ms error:', e.message, e.cause?.code ?? ''); }
process.exit(0);
