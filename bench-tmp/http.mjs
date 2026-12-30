export const httpClient = (base, token, extra = {}) => {
  let sid, id = 1; const c = { bytes: 0 };
  c.raw = async (method, params, notify) => {
    const r = await fetch(`${base}/mcp`, { method: 'POST', headers: { 'content-type': 'application/json', accept: 'application/json, text/event-stream', ...extra, authorization: `Bearer ${token}`, ...(sid ? { 'mcp-session-id': sid } : {}) }, body: JSON.stringify({ jsonrpc: '2.0', ...(notify ? {} : { id: id++ }), method, params }) });
    sid = r.headers.get('mcp-session-id') ?? sid; const t = await r.text(); c.bytes += t.length; if (notify) return;
    if (!r.ok) throw new Error(`${r.status} ${t}`); const m = JSON.parse(t); if (m.error) throw new Error(m.error.message); return m.result;
  };
  c.text = async (method, params) => { const r = await fetch(`${base}/mcp`, { method: 'POST', headers: { 'content-type': 'application/json', authorization: `Bearer ${token}`, 'mcp-session-id': sid }, body: JSON.stringify({ jsonrpc: '2.0', id: id++, method, params }) }); return r.text(); };
  c.init = async () => { await c.raw('initialize', { protocolVersion: '2025-06-18', capabilities: {}, clientInfo: { name: 'b', version: '0' } }); await c.raw('notifications/initialized', {}, true); };
  c.call = async (name, args = {}) => { const r = await c.raw('tools/call', { name, arguments: args }); if (r.isError) throw new Error(r.content[0].text); return r.structuredContent; };
  c.close = () => fetch(`${base}/mcp`, { method: 'DELETE', headers: { authorization: `Bearer ${token}`, 'mcp-session-id': sid } }).then((r) => r.text());
  return c;
};
