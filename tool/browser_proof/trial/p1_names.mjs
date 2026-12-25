// Early name lookups: detector check first (a plain fetch), then hints.
import { site, filter, launch, sleep, RTC } from './lib.mjs'; import fs from 'node:fs';
const r = Math.random().toString(36).slice(2, 8);
const A = await site('app', (q, s) => { s.setHeader('content-type', 'text/html'); s.setHeader('x-dns-prefetch-control', 'on'); s.end(`<!doctype html><link rel=dns-prefetch href="//early-link-${r}.example.com"><link rel=dns-prefetch href="https://early-link2-${r}.example.com/"><a href="https://early-anchor-${r}.example.com/">x</a>`); });
for (const channel of ['chrome', 'msedge']) for (const mode of ['control', 'strict']) {
  const f = mode === 'control' ? null : await filter({ mode, allowed: ['app.test:443'], map: { 'app.test:443': A.port } }); const nl = `names-${channel}-${mode}.json`;
  const b = await launch({ f, channel, netlog: `${process.cwd()}/${nl}`, args: [RTC, ...(f ? [] : [`--host-resolver-rules=MAP app.test:443 127.0.0.1:${A.port}`])] });
  const p = await b.newPage(); await p.goto('https://app.test/'); await sleep(1500);
  await p.evaluate(`fetch('https://early-fetch-${r}.example.com/',{mode:'no-cors'}).catch(()=>{})`); await sleep(2500);
  await b.close(); await sleep(400);
  const j = JSON.parse(fs.readFileSync(nl, 'utf8')); const T = Object.fromEntries(Object.entries(j.constants.logEventTypes).map(([k, v]) => [v, k]));
  const out = {}; for (const e of j.events) { const t = JSON.stringify(e.params || {}); for (const n of ['early-link', 'early-link2', 'early-anchor', 'early-fetch']) if (t.includes(`${n}-${r}`)) (out[n] ??= new Set()).add(T[e.type]); }
  const seen = {}; for (const n of ['early-link', 'early-link2', 'early-anchor', 'early-fetch']) seen[n] = [...(out[n] || [])].filter(x => /RESOLVER|DNS/.test(x)).join(',') || 'no lookup';
  console.log(channel, mode, JSON.stringify(seen), f ? 'filter: ' + f.log.join('; ') : ''); f?.close();
}
A.close(); process.exit(0);
