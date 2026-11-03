// OPTIONAL local CORS proxy for the fruit / grape counter. The app now calls
// api.crop-o.com directly (also in Chrome); use this ONLY if Chrome blocks that
// with a CORS error, and set FRUIT_PROXY_BASE_URL in assets/app.env to use it. Browsers block calls to
// api.crop-o.com unless that server sends CORS headers; this proxy sits on
// localhost, forwards the upload, and adds them. Phones/emulators don't use it.
//
//   Start it (from the project root) BEFORE running the app in Chrome:
//       node fruit_proxy_server.js
//   Check it:   http://localhost:3001/health
//
// Fixes over the earlier version:
//  * It only loaded Node's `http` module, so ANY https target (every real
//    scanner host) threw ERR_INVALID_PROTOCOL and crashed the proxy on the
//    first upload. It now uses `https` for https targets.
//  * The target defaulted to the old Hugging Face space. It now defaults to
//    https://api.crop-o.com, and reads HF_SCANNER_BASE_URL from the
//    environment OR from assets/app.env (the README only mentioned a .env
//    the script never read), so it always matches what the phone app uses.
//  * Errors no longer take the whole proxy down.

const http = require('http');
const https = require('https');
const fs = require('fs');
const path = require('path');
const { URL } = require('url');

// Minimal reader for KEY=VALUE lines in assets/app.env (no extra packages).
function fromAppEnv(key) {
  try {
    const file = path.join(__dirname, 'assets', 'app.env');
    for (const line of fs.readFileSync(file, 'utf8').split(/\r?\n/)) {
      const s = line.trim();
      if (!s || s.startsWith('#')) continue;
      const i = s.indexOf('=');
      if (i > 0 && s.slice(0, i).trim() === key) return s.slice(i + 1).trim();
    }
  } catch (_) { /* no env file: fall back to the default */ }
  return '';
}

const PORT = Number(process.env.PORT || 3001);
const HF_BASE = (process.env.HF_SCANNER_BASE_URL ||
  fromAppEnv('HF_SCANNER_BASE_URL') || 'https://api.crop-o.com').replace(/\/+$/, '');
const UPSTREAM_TIMEOUT_MS = 120000; // image/video detection can be slow

function sendCors(req, res) {
  res.setHeader('Access-Control-Allow-Origin', '*');
  res.setHeader('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
  // Echo back whatever the browser asked to send; '*' does not cover
  // 'Authorization' in browsers.
  res.setHeader('Access-Control-Allow-Headers',
    req.headers['access-control-request-headers'] || '*');
  res.setHeader('Access-Control-Max-Age', '86400');
}

function readBody(req) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    req.on('data', (c) => chunks.push(Buffer.from(c)));
    req.on('end', () => resolve(Buffer.concat(chunks)));
    req.on('error', reject);
  });
}

function json(res, status, obj) {
  if (res.headersSent) return;
  res.writeHead(status, { 'Content-Type': 'application/json' });
  res.end(JSON.stringify(obj));
}

const server = http.createServer(async (req, res) => {
  try {
    const requestUrl = new URL(req.url, `http://${req.headers.host || 'localhost'}`);
    const pathname = requestUrl.pathname;
    sendCors(req, res);

    if (req.method === 'OPTIONS') { res.writeHead(204); return res.end(); }
    if (pathname === '/health' || pathname === '/ping') {
      return json(res, 200, { ok: true, target: HF_BASE });
    }
    if (!pathname.startsWith('/api/fruit/')) {
      return json(res, 404, { error: 'Unknown proxy route' });
    }

    const targetUrl = new URL(`${HF_BASE}${pathname.replace(/^\/api\/fruit/, '')}`);
    if (requestUrl.search) targetUrl.search = requestUrl.search;

    const body = await readBody(req);
    const headers = { ...req.headers };
    // Drop browser-specific headers: the origin/referer are localhost, which
    // some servers reject, and content-length is recomputed below.
    for (const h of ['host', 'connection', 'content-length', 'origin', 'referer',
                     'sec-fetch-site', 'sec-fetch-mode', 'sec-fetch-dest']) delete headers[h];
    headers['host'] = targetUrl.host;
    if (body.length > 0) headers['content-length'] = String(body.length);

    const isHttps = targetUrl.protocol === 'https:';
    const started = Date.now();
    const upstream = (isHttps ? https : http).request({
      hostname: targetUrl.hostname,
      port: targetUrl.port || (isHttps ? 443 : 80),
      path: `${targetUrl.pathname}${targetUrl.search}`,
      method: req.method,
      headers,
      timeout: UPSTREAM_TIMEOUT_MS,
    }, (upRes) => {
      const chunks = [];
      upRes.on('data', (c) => chunks.push(Buffer.from(c)));
      upRes.on('end', () => {
        const data = Buffer.concat(chunks);
        const out = { ...upRes.headers };
        delete out['transfer-encoding'];
        delete out['connection'];
        for (const k of Object.keys(out)) if (k.startsWith('access-control-')) delete out[k];
        out['content-length'] = String(data.length);
        out['Access-Control-Allow-Origin'] = '*';
        res.writeHead(upRes.statusCode || 502, out);
        res.end(data);
        console.log(`${req.method} ${pathname} -> ${upRes.statusCode} (${Date.now() - started} ms)`);
      });
    });
    upstream.on('timeout', () => upstream.destroy(new Error('upstream timed out')));
    upstream.on('error', (err) => {
      console.log(`${req.method} ${pathname} -> 502 (${String(err)})`);
      json(res, 502, { error: 'Fruit proxy failed', details: String(err) });
    });
    if (body.length > 0) upstream.write(body);
    upstream.end();
  } catch (err) {
    console.log(`proxy error: ${String(err)}`);
    json(res, 500, { error: 'Fruit proxy error', details: String(err) });
  }
});

server.listen(PORT, () => {
  console.log(`Fruit proxy listening on http://localhost:${PORT}`);
  console.log(`Forwarding to ${HF_BASE}`);
});
