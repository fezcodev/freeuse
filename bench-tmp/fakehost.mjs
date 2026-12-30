// Stands in for the native host and extension: answers on the engine's unix socket. node fakehost.mjs SOCKET DIR
import { createServer } from 'node:net'; import { readFileSync, readdirSync, rmSync } from 'node:fs';
const [sock, dir] = process.argv.slice(2); const P = {}; for (const f of readdirSync(dir)) P[f.replace('.json', '')] = JSON.parse(readFileSync(`${dir}/${f}`)); rmSync(sock, { force: true });
createServer((c) => { let b = Buffer.alloc(0); c.on('error', () => {}); c.on('data', (d) => { b = Buffer.concat([b, d]); while (b.length >= 4 && b.length >= 4 + b.readUInt32LE()) { const n = b.readUInt32LE(); const m = JSON.parse(b.subarray(4, 4 + n)); b = b.subarray(4 + n);
  const o = Buffer.from(JSON.stringify({ jsonrpc: '2.0', id: m.id, result: P[m.params?.commandParams?.expression] ?? {} })); const h = Buffer.alloc(4); h.writeUInt32LE(o.length); c.write(Buffer.concat([h, o])); } }); }).listen(sock);
