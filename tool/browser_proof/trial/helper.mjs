// Trial helper: five tools over a pipe, one JSON object a line. Not the product.
import { chromium } from 'playwright-core'; import readline from 'node:readline'; import crypto from 'node:crypto'; import { pathToFileURL } from 'node:url';
const TOOLS = ['open_page', 'read_page', 'click', 'type_text', 'choose_option'];
const FIELD = new Set(['textbox', 'searchbox', 'spinbutton', 'combobox', 'listbox', 'slider']);
class No extends Error { constructor(code, msg) { super(msg); this.code = code; } }

export function scrubber(state) {
  const vals = new Set(); const add = v => { if (typeof v === 'string' && v.length >= 8) vals.add(v); };
  const deep = v => { if (typeof v === 'string') { add(v); if (/^[[{"]/.test(v)) try { deep(JSON.parse(v)); } catch {} } else if (v && typeof v === 'object') Object.values(v).forEach(deep); };
  for (const c of state?.cookies ?? []) { add(c.value); try { add(decodeURIComponent(c.value)); } catch {} }
  for (const o of state?.origins ?? []) { for (const i of o.localStorage ?? []) deep(i.value); deep(o.indexedDB ?? []); }
  const forms = new Set();
  for (const v of vals) { const b = Buffer.from(v);
    for (const f of [v, encodeURIComponent(v), encodeURIComponent(encodeURIComponent(v)), encodeURI(v), JSON.stringify(v).slice(1, -1), v.replace(/&/g, '&amp;').replace(/"/g, '&quot;'), b.toString('hex')]) forms.add(f);
    // Base64 of a text that holds it, at each of the three places it can start.
    for (let k = 0; k < 3; k++) { const e = Buffer.concat([Buffer.alloc(k), b]).toString('base64').replace(/=+$/, ''); const cut = e.slice(k ? k + 1 : 0, b.length % 3 === (3 - k) % 3 ? undefined : -1); if (cut.length >= 8) { forms.add(cut); forms.add(cut.replace(/\+/g, '-').replace(/\//g, '_')); } } }
  const list = [...forms].filter(f => f.length >= 8).sort((a, b) => b.length - a.length).map(f => f.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'));
  const re = list.length ? new RegExp(list.join('|'), 'gi') : null; return { clean: s => re ? s.replace(re, '[hidden]') : s, count: list.length };
}
// Runs in the page: what a person would need to know of an element.
const FACTS = el => { const f = el.form || el.closest('form'); const r = el.getBoundingClientRect(); const x = r.x + r.width / 2, y = r.y + r.height / 2; const root = el.getRootNode(); const top = r.width && r.height ? root.elementFromPoint(x, y) : null;
  const a = el.closest('a[href]'); const id = `${el.name || ''} ${el.id || ''} ${el.autocomplete || ''} ${el.getAttribute('aria-label') || ''}`;
  return { tag: el.tagName, type: el.type || '', name: (el.getAttribute('aria-label') || el.innerText || el.value || el.title || '').trim().slice(0, 200), href: a ? a.href : '', formAction: f && !a ? (el.formAction && el.hasAttribute('formaction') ? el.formAction : f.action) : '', formMethod: f && !a ? f.method : '', opensIn: (a || f)?.target || '',
    covered: !(top && (top === el || el.contains(top) || top.contains(el) && top.tagName === 'LABEL')), secret: el.type === 'password' || /\bcc-|one-time-code|password/.test(el.autocomplete || '') || /card.?n|cvc|cvv|passw|passcode|\botp\b|one.?time/i.test(id), page: location.href, connected: el.isConnected }; };

export class Helper {
  constructor() { this.typed = new Map(); this.targets = new Map(); this.n = 0; }
  async start(c) { this.c = c; this.scrub = scrubber(c.session);
    this.browser = await chromium.launch({ channel: c.channel ?? 'chrome', headless: false, chromiumSandbox: true, proxy: c.proxy, args: ['--window-position=-3000,-3000', '--webrtc-ip-handling-policy=disable_non_proxied_udp', ...(c.args ?? [])] });
    this.ctx = await this.browser.newContext({ storageState: c.session, serviceWorkers: 'block', acceptDownloads: false }); this.page = await this.ctx.newPage();
    this.ctx.on('page', p => { if (p !== this.page) p.close().catch(() => {}); }); this.page.on('dialog', d => d.dismiss().catch(() => {}));
    return { browser: this.browser.version() }; }
  onSite(u) { let h; try { h = new URL(u); } catch { return false; } return h.protocol === 'https:' && this.c.sites.includes(h.hostname); }
  // The secret or person-typed values on the page now, to take out wherever they show.
  async fieldValues() { const out = []; for (const f of this.page.frames()) try { out.push(...await f.evaluate(() => { const o = []; const walk = r => { for (const e of r.querySelectorAll('*')) { if (e.shadowRoot) walk(e.shadowRoot); if (e.matches('input,textarea') && !['checkbox', 'radio', 'button', 'submit', 'file', 'hidden'].includes(e.type) && e.value) o.push(e.value); else if (e.isContentEditable && !e.parentElement?.isContentEditable && e.innerText.trim()) o.push(e.innerText.trim()); } }; walk(document); return o; })); } catch {} return out; }
  async read(start = 0) { if (!this.onSite(this.page.url())) throw new No('other_site', 'The page is on a site that isn\'t approved.');
    const own = new Set(this.typed.values()); const hide = (await this.fieldValues()).filter(v => !own.has(v)); const tree = await this.page.ariaSnapshotJSON({ mode: 'ai' }); const title = await this.page.title(); const lines = [];
    const clean = s => { let t = String(s); if (!this.c.ownApp || true) for (const v of hide) if (v.length >= 3) t = t.split(v).join('[filled]'); return this.scrub.clean(t).replace(/\s+/g, ' '); };
    const walk = (n, d) => { if (typeof n === 'string') { lines.push('  '.repeat(d) + clean(n)); return; } const field = FIELD.has(n.role); let l = '  '.repeat(d) + '- ' + n.role; if (n.name) l += ` "${clean(n.name)}"`; if (n.ref) l += ` [${n.ref}]`; if (n.checked) l += ' (checked)'; if (n.selected) l += ' (selected)'; if (n.disabled) l += ' (off)'; if (n.url) l += ` -> ${clean(n.url)}`; if (n.text) l += ': ' + (field && !own.has(n.text) ? '[filled]' : clean(n.text)); lines.push(l); for (const k of n.children ?? []) walk(k, d + 1); };
    for (const n of [].concat(tree)) walk(n, 0);
    const all = `Title: ${clean(title)}\nAddress: ${clean(this.page.url())}\n${lines.join('\n')}`; const part = all.slice(start, start + 20000); return part + (start + 20000 < all.length ? `\n[Goes on at ${start + 20000}]` : ''); }
  // Step one of an action: what it is about. The studio decides on this.
  async describe(tool, args) { if (!TOOLS.includes(tool)) throw new No('no_tool', 'There is no such tool.'); if (tool === 'open_page') { if (!this.onSite(args.address)) throw new No('other_site', 'That site isn\'t approved.'); return { address: args.address }; } if (tool === 'read_page') return {};
    if (!/^(f\d+)?e\d+$/.test(String(args.ref))) throw new No('bad_ref', 'No such element.');
    const h = await this.page.getByRef(args.ref).elementHandle({ timeout: 1500 }).catch(() => null); if (!h) throw new No('gone', 'That element isn\'t there.'); const f = await h.evaluate(FACTS);
    if (!this.onSite(f.page)) throw new No('other_site', 'That part of the page is another site\'s.'); if (tool === 'type_text' && f.secret) throw new No('secret_field', 'Passwords and card numbers are yours to type.'); if (f.covered) throw new No('covered', 'Something covers it.');
    const id = ++this.n; this.targets.set(id, { tool, args: JSON.stringify(args), h, facts: JSON.stringify(f) }); return { target: id, site: new URL(f.page).hostname, ...f }; }
  async act(tool, args, target) { if (!TOOLS.includes(tool)) throw new No('no_tool', 'There is no such tool.');
    if (tool === 'open_page') { await this.describe(tool, args); await this.page.goto(args.address, { waitUntil: 'domcontentloaded', timeout: 15000 }).catch(e => { throw new No('not_opened', 'The page didn\'t open.'); }); return this.read(); }
    if (tool === 'read_page') return this.read(Number(args.start) || 0);
    const t = this.targets.get(target); this.targets.delete(target); if (!t || t.tool !== tool || t.args !== JSON.stringify(args)) throw new No('not_asked', 'That action wasn\'t looked at first.');
    let now; try { now = JSON.stringify(await t.h.evaluate(FACTS)); } catch { now = ''; } if (now !== t.facts) throw new No('changed', 'It changed since you were asked, so nothing was done.');
    if (tool === 'click') await t.h.click({ timeout: 3000 }).catch(() => { throw new No('not_clicked', 'It couldn\'t be clicked.'); });
    if (tool === 'type_text') { await t.h.fill(String(args.text), { timeout: 3000 }); this.typed.set(args.ref, await t.h.evaluate(e => e.value ?? e.innerText)); }
    if (tool === 'choose_option') await t.h.selectOption({ label: String(args.option) }, { timeout: 3000 }); return 'Done.'; }
  async leaving(v) { const own = new Set(this.typed.values()); const hide = this.page ? (await this.fieldValues()).filter(x => !own.has(x) && x.length >= 3) : [];
    const go = x => typeof x === 'string' ? this.scrub.clean(hide.reduce((t, y) => t.split(y).join('[filled]'), x)) : Array.isArray(x) ? x.map(go) : x && typeof x === 'object' ? Object.fromEntries(Object.entries(x).map(([k, y]) => [k, go(y)])) : x; return go(v); }
  async close() { await this.browser?.close(); } }

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  const h = new Helper(); const say = o => process.stdout.write(JSON.stringify(o) + '\n'); const rl = readline.createInterface({ input: process.stdin });
  rl.on('line', async line => { let m; try { m = JSON.parse(line); } catch { return say({ error: 'bad_message' }); } try { let r; if (m.do === 'start') r = await h.start(m.config); else if (m.do === 'describe') r = await h.describe(m.tool, m.args ?? {}); else if (m.do === 'act') r = await h.act(m.tool, m.args ?? {}, m.target); else if (m.do === 'session') r = await h.ctx.storageState({ indexedDB: true }); else throw new No('no_tool', 'There is no such tool.'); say({ id: m.id, ok: m.do === 'session' || m.do === 'start' ? r : await h.leaving(r) }); } catch (e) { say({ id: m.id, error: e instanceof No ? e.code : 'failed', message: e instanceof No ? e.message : 'It didn\'t work.' }); } });
  rl.on('close', async () => { await h.close().catch(() => {}); process.exit(0); });
}
