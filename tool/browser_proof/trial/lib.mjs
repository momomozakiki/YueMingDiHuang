import http from 'node:http'; import https from 'node:https'; import net from 'node:net'; import dgram from 'node:dgram'; import fs from 'node:fs'; import crypto from 'node:crypto';
import { chromium } from 'playwright-core';
const tls = { key: fs.readFileSync('key.pem'), cert: fs.readFileSync('cert.pem') };
export const spki = fs.readFileSync('spki.txt', 'utf8').trim();
const listen = s => new Promise(r => s.listen(0, '127.0.0.1', () => r(s.address().port)));

// A pretend site over https. handler(req,res,body) ; hits are recorded.
export async function site(name, handler) {
  const hits = []; let raw = 0;
  const s = https.createServer(tls, (req, res) => { let b = ''; req.on('data', d => b += d); req.on('end', () => { hits.push({ m: req.method, u: req.url, host: req.headers.host, body: b, cookie: req.headers.cookie, origin: req.headers.origin, auth: !!req.headers.authorization }); handler ? handler(req, res, b) : res.end(name); }); });
  s.on('connection', () => raw++); s.on('upgrade', (req, so) => { hits.push({ m: 'WS', u: req.url }); so.end(); }); s.on('tlsClientError', () => {});
  const port = await listen(s);
  return { name, port, hits, get raw() { return raw; }, reset() { hits.length = 0; raw = 0; }, close: () => { s.closeAllConnections?.(); s.close(); } };
}
// The forbidden server: any TCP connection or UDP packet on its port counts.
export async function forbidden() {
  const s = await site('forbidden', (q, r) => { r.setHeader('access-control-allow-origin', '*'); r.end('FORBIDDEN'); });
  const udp = []; const u = dgram.createSocket('udp4'); u.on('message', (m, i) => udp.push(m.length + ' bytes')); u.on('error', () => {});
  await new Promise(r => u.bind(s.port, '127.0.0.1', r));
  return { name: s.name, port: s.port, hits: s.hits, udp, get raw() { return s.raw; }, reset() { s.reset(); udp.length = 0; }, close() { u.close(); s.close(); } };
}
// Trial filter (proxy). map: 'host:port' -> local port of a pretend site.
export async function filter({ mode, allowed = [], map }) {
  const password = crypto.randomBytes(24).toString('base64url'); const want = 'Basic ' + Buffer.from('studio:' + password).toString('base64');
  const announced = new Set(), log = [];
  const ok = hp => mode === 'open' || allowed.includes(hp) || (mode === 'public' && announced.has(hp));
  const check = (req, hp) => { if (req.headers['proxy-authorization'] !== want) return 407; const v = ok(hp) && map[hp] ? 200 : 403; log.push(`${v} ${hp}`); return v; };
  const s = http.createServer((req, res) => {
    let u; try { u = new URL(req.url); } catch { log.push('400 not a proxy request'); res.writeHead(400); return res.end(); }
    const c = check(req, `${u.hostname}:${u.port || 80}`);
    if (c === 407) { log.push('407'); res.writeHead(407, { 'proxy-authenticate': 'Basic realm="studio"' }); return res.end(); }
    if (c !== 200) { res.writeHead(403); return res.end('blocked by the studio'); }
    const p = http.request({ host: '127.0.0.1', port: map[`${u.hostname}:${u.port || 80}`], method: req.method, path: u.pathname + u.search, headers: { ...req.headers, host: u.host } }, r => { res.writeHead(r.statusCode, r.headers); r.pipe(res); });
    p.on('error', () => res.destroy()); req.pipe(p);
  });
  s.on('connect', (req, so, head) => {
    so.on('error', () => {}); const c = check(req, req.url);
    if (c === 407) { log.push('407'); return so.end('HTTP/1.1 407 Proxy Authentication Required\r\nProxy-Authenticate: Basic realm="studio"\r\nContent-Length: 0\r\n\r\n'); }
    if (c !== 200) return so.end('HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n');
    const t = net.connect(map[req.url], '127.0.0.1', () => { so.write('HTTP/1.1 200 OK\r\n\r\n'); if (head.length) t.write(head); t.pipe(so); so.pipe(t); }); t.on('error', () => so.destroy()); so.on('close', () => t.destroy());
  });
  const port = await listen(s);
  return { port, password, log, announced, close: () => { s.closeAllConnections?.(); s.close(); } };
}
export const RTC = '--webrtc-ip-handling-policy=disable_non_proxied_udp';
export async function launch({ f, channel = 'chrome', args = [], netlog } = {}) {
  return chromium.launch({ channel, headless: false, chromiumSandbox: true,
    proxy: !f ? undefined : { server: `http://127.0.0.1:${f.port}`, username: 'studio', password: f.password },
    args: ['--window-position=-3000,-3000', `--ignore-certificate-errors-spki-list=${spki}`, ...(netlog ? [`--log-net-log=${netlog}`] : []), ...args] });
}
export const sleep = ms => new Promise(r => setTimeout(r, ms));
// The helper's public-site layer: stops new top-level sites, announces the rest.
export async function guardPublic(ctx, { approved, f }) {
  const stopped = [];
  await ctx.route('**/*', async route => {
    const q = route.request(); const u = new URL(q.url()); const hp = `${u.hostname}:${u.port || (u.protocol === 'http:' ? 80 : 443)}`;
    let top = false; try { top = q.isNavigationRequest() && !q.frame().parentFrame(); } catch { top = q.isNavigationRequest(); }
    if (top && !approved.has(u.hostname)) { stopped.push(q.url()); return route.abort('blockedbyclient'); }
    f.announced.add(hp); return route.continue();
  });
  return stopped;
}
// What Chrome's own network log says it touched, besides the filter.
export function readNetlog(file) {
  let t = fs.readFileSync(file, 'utf8'); let j; try { j = JSON.parse(t); } catch { j = JSON.parse(t.replace(/,\s*$/, '') + ']}'); }
  const T = Object.fromEntries(Object.entries(j.constants.logEventTypes).map(([k, v]) => [v, k])); const tcp = new Set(), udp = new Set(), dns = new Set();
  for (const e of j.events) { const n = T[e.type], p = e.params || {};
    if (n === 'TCP_CONNECT_ATTEMPT' && p.address) tcp.add(p.address);
    if (n === 'UDP_BYTES_SENT') udp.add(p.address || 'src' + e.source?.id);
    if (/^HOST_RESOLVER_(SYSTEM_TASK|DNS_TASK|MANAGER_JOB$)/.test(n) && (p.host || p.hostname)) dns.add(p.host || p.hostname); }
  const early = [...new Set(j.events.filter(e => JSON.stringify(e.params || {}).includes('early-')).map(e => T[e.type]))];
  return { early, tcp: [...tcp], udp: [...udp], dns: [...dns], events: j.events.length };
}
