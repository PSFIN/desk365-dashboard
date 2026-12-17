// Streamline proxy for the daily vacancy job only. Callers must send the X-Proxy-Key header, and only
// the three read-only methods that job needs are passed on.
// The Streamline token and the proxy key are Cloudflare secrets (STREAMLINE_TOKEN_KEY,
// STREAMLINE_TOKEN_SECRET, PROXY_KEY). Never write them into this file.
const ALLOWED = new Set(['GetPropertyList', 'GetReservations', 'GetHousekeepingCleaningReport']);

const reply = (status, body) =>
  new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });

export default {
  async fetch(request, env) {
    if (!env.PROXY_KEY || request.headers.get('X-Proxy-Key') !== env.PROXY_KEY) return reply(401, { error: 'Not allowed' });
    if (request.method !== 'POST') return reply(405, { error: 'Method not allowed' });

    let body;
    try { body = await request.json(); } catch { return reply(400, { error: 'Bad JSON' }); }
    if (!ALLOWED.has(body?.methodName)) return reply(403, { error: 'Method not allowed' });

    const res = await fetch('https://web.streamlinevrs.com/api/json', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        methodName: body.methodName,
        params: { ...(body.params || {}), token_key: env.STREAMLINE_TOKEN_KEY, token_secret: env.STREAMLINE_TOKEN_SECRET },
      }),
    });
    return new Response(res.body, { status: res.status, headers: { 'Content-Type': 'application/json' } });
  },
};
