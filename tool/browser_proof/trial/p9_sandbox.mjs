// Proofs 7 and 9: sandbox state as Chrome itself reports it. Prints JSON.
import { chromium } from 'playwright-core';
const only = process.argv[2];
if (process.argv[3] === 'wait') await new Promise(r => process.stdin.once('data', r));
for (const channel of ['chrome', 'msedge']) for (const sandbox of [true, false]) {
  if (only === 'on' && !sandbox) continue;
  const out = { channel, asked: sandbox };
  let b;
  try {
    b = await chromium.launch({ channel, headless: false, chromiumSandbox: sandbox, args: ['--window-position=-3000,-3000'] });
    out.version = b.version();
    const p = await b.newPage();
    await p.goto(channel === 'msedge' ? 'edge://sandbox' : 'chrome://sandbox');
    await p.waitForTimeout(2500);
    const t = await p.evaluate(() => {
      const all = []; const walk = r => { for (const e of r.querySelectorAll('*')) { if (e.shadowRoot) walk(e.shadowRoot); if (e.tagName === 'TR') all.push([...e.children].map(c => c.innerText.trim()).join(' | ')); } };
      walk(document); return { rows: all, body: document.body.innerText.slice(0, 1500) };
    });
    out.rows = t.rows.filter(r => /renderer|gpu|network|utility|process|sandbox/i.test(r)).slice(0, 14);
    if (!out.rows.length) out.body = t.body;
  } catch (e) { out.error = String(e.message).split('\n').slice(0, 4).join(' / '); }
  finally { await b?.close().catch(() => {}); }
  console.log(JSON.stringify(out, null, 1));
}
process.exit(0);
