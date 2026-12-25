import { site, filter, sleep, spki, RTC } from './lib.mjs'; import { chromium } from 'playwright-core'; import fs from 'node:fs'; import os from 'node:os'; import path from 'node:path';
const echo = await site('echo', (q, r) => { r.setHeader('content-type', 'text/html'); if (!q.headers.authorization) { r.writeHead(401, { 'www-authenticate': 'NTLM' }); return r.end('<p>ASKED</p>'); } r.end('GOT'); });
const map = { 'app.test:443': echo.port };
for (const channel of ['chrome', 'msedge']) for (const kind of ['ours', 'control: normal profile that may use Windows sign-in']) {
  const f = await filter({ mode: 'strict', allowed: ['app.test:443'], map }); echo.reset(); const ours = kind === 'ours';
  const o = { channel, headless: false, chromiumSandbox: true, proxy: { server: `http://127.0.0.1:${f.port}`, username: 'studio', password: f.password }, args: ['--window-position=-3000,-3000', `--ignore-certificate-errors-spki-list=${spki}`, RTC, ...(ours ? [] : ['--auth-server-allowlist=*'])] };
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'proof7-')); let b, ctx; if (ours) { b = await chromium.launch(o); ctx = await b.newContext(); } else ctx = await chromium.launchPersistentContext(dir, o);
  const p = await ctx.newPage(); let st; await p.goto('https://app.test/', { timeout: 8000 }).then(r => st = r?.status()).catch(e => st = e.message.split('\n')[0].slice(0, 60)); await sleep(6000);
  const names = [...new Set(f.log.filter(l => l.startsWith('403')).map(l => l.slice(4).replace(':443', '')))];
  console.log(`${channel} | ${kind} | requests that arrived: ${echo.hits.length}, with a Windows sign-in: ${echo.hits.filter(h => h.auth).length} | status ${st} | cookies ${(await ctx.cookies()).length} | browser's own traffic refused: ${names.length} (${names.filter(n => /login|live\.com|account|office|outlook|sso|graph/i.test(n)).join(' ') || 'no account address'})`);
  await (b ?? ctx).close(); f.close(); fs.rmSync(dir, { recursive: true, force: true }); }
process.exit(0);
