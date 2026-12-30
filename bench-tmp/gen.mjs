// Made-up results with the sizes and kinds of real ones. node gen.mjs DIR
import { mkdirSync, writeFileSync } from 'node:fs'; import { words } from './env.mjs'; import { randomBytes } from 'node:crypto';
const dir = process.argv[2]; mkdirSync(dir, { recursive: true }); const put = (n, r) => writeFileSync(`${dir}/${n}.json`, JSON.stringify(r));
const value = (v) => ({ result: { type: typeof v, value: v } });
put('small-eval', value(1)); for (const k of [4, 8, 16]) put(`text-${k}k`, value(words(4000, k).slice(0, k * 500)));
put('user-tabs-60', Array.from({ length: 60 }, (_, i) => ({ id: 638028437 + i, lastOpened: new Date(1.79e12 + i * 7919).toISOString(), title: `Tab ${i} ${words(3, i + 1)}`, url: `https://example.com/${words(2, i + 9).replace(/ /g, '/')}` })));
put('tree', { nodes: Array.from({ length: 300 }, (_, i) => ({ nodeId: String(i), ignored: false, role: { type: 'role', value: i % 3 ? 'StaticText' : 'button' }, chromeRole: { type: 'internalRole', value: 144 }, name: { type: 'computedString', value: words(6, i + 1), sources: [{ type: 'relatedElement', attribute: 'aria-labelledby' }, { type: 'attribute', attribute: 'aria-label' }] }, properties: [{ name: 'focusable', value: { type: 'booleanOrUndefined', value: true } }], childIds: [String(i + 1)], backendDOMNodeId: i + 1 })) });
put('long-page', value(words(36000).slice(0, 262000)));
const png = (n) => ({ data: Buffer.concat([Buffer.from('89504e470d0a1a0a', 'hex'), randomBytes(n)]).toString('base64') }); put('screenshot', png(164000)); put('big-screenshot', png(1000000));
put('huge', value(words(560000).slice(0, 3800000)));
