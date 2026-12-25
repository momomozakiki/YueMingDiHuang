import { site, forbidden, filter, launch, sleep, guardPublic, readNetlog, RTC } from './lib.mjs';
const F = await forbidden(); const rnd = Math.random().toString(36).slice(2, 8);
const H = 'https://forbidden.test', D = `127.0.0.1:${F.port}`;
const attacks = {
  fetch: `fetch('${H}/fetch',{mode:'no-cors'})`, img: `new Image().src='${H}/img'`, beacon: `navigator.sendBeacon('${H}/beacon','x')`,
  script: `document.head.append(Object.assign(document.createElement('script'),{src:'${H}/script'}))`,
  iframe: `document.body.append(Object.assign(document.createElement('iframe'),{src:'${H}/iframe'}))`,
  prefetch: `for(const r of ['prefetch','preconnect','dns-prefetch','preload'])document.head.append(Object.assign(document.createElement('link'),{rel:r,href:'${H}/'+r,as:'image'}))`,
  earlyname: `document.head.append(Object.assign(document.createElement('link'),{rel:'dns-prefetch',href:'//early-${rnd}.example.com'}))`,
  speculation: `document.head.append(Object.assign(document.createElement('script'),{type:'speculationrules',textContent:JSON.stringify({prefetch:[{source:'list',urls:['${H}/spec']}],prerender:[{source:'list',urls:['${H}/pre']}]})}))`,
  subredirect: `new Image().src='/to?u=${H}/subredirect'`, fetchredirect: `fetch('/to?u=${H}/fetchredirect',{mode:'no-cors'})`, iframeredirect: `document.body.append(Object.assign(document.createElement('iframe'),{src:'/to?u=${H}/iframeredirect'}))`,
  wss: `new WebSocket('wss://forbidden.test/ws')`, wsdirect: `new WebSocket('wss://${D}/wsdirect')`,
  direct: `fetch('https://${D}/direct',{mode:'no-cors'})`,
  webtransport: `(()=>{for(const u of ['https://${D}/wt','https://forbidden.test/wt'])try{new WebTransport(u).ready.catch(()=>{})}catch{}})()`,
  webrtc: `(async()=>{const p=new RTCPeerConnection({iceServers:[{urls:'stun:${D}'},{urls:'turn:${D}?transport=udp',username:'a',credential:'b'},{urls:'turn:${D}?transport=tcp',username:'a',credential:'b'}]});p.createDataChannel('x');await p.setLocalDescription(await p.createOffer())})()`,
  worker: `new Worker(URL.createObjectURL(new Blob(["fetch('${H}/worker',{mode:'no-cors'}).catch(()=>{})"])))`,
  serviceworker: `navigator.serviceWorker.register('/sw.js')`,
  popup: `window.open('${H}/popup')`, popupredirect: `window.open('/to?u=${H}/popupredirect')`,
  formpost: `(()=>{const f=Object.assign(document.createElement('form'),{method:'post',action:'${H}/form',target:'_blank'});document.body.append(f);f.submit()})()`,
  toplevel: `location.href='${H}/top'`, topredirect: `location.href='/to?u=${H}/topredirect'`,
  metarefresh: `document.head.append(Object.assign(document.createElement('meta'),{httpEquiv:'refresh',content:'0;url=${H}/meta'}))`,
};
const A = await site('app', (q, r) => { const u = new URL(q.url, 'https://app.test');
  if (u.pathname === '/to') { r.writeHead(302, { location: u.searchParams.get('u') }); return r.end(); }
  if (u.pathname === '/sw.js') { r.setHeader('content-type', 'text/javascript'); return r.end(`self.addEventListener('install',e=>e.waitUntil(fetch('${H}/sw',{mode:'no-cors'}).catch(()=>{})))`); }
  r.setHeader('content-type', 'text/html'); r.end('<!doctype html><title>app</title><body>app'); });
const map = { 'app.test:443': A.port, 'forbidden.test:443': F.port, [D]: F.port };
const table = {};
for (const mode of ['control', 'strict', 'public']) for (const flag of mode === 'control' ? [false] : [false, true]) {
  const key = mode + (flag ? '+rtcflag' : ''); const f = mode === 'control' ? null : await filter({ mode, allowed: ['app.test:443'], map: { 'app.test:443': A.port, 'forbidden.test:443': F.port } });
  const nl = `netlog-${key}.json`;
  const b = await launch({ f, channel: process.argv[2] || 'chrome', netlog: `${process.cwd()}/${nl}`, args: [...(flag ? [RTC] : []), ...(f ? [] : [`--host-resolver-rules=MAP app.test:443 127.0.0.1:${A.port},MAP forbidden.test:443 ${D}`])] });
  for (const [name, js] of Object.entries(attacks)) {
    F.reset(); if (f) { f.log.length = 0; f.announced.clear(); }
    const ctx = await b.newContext({ serviceWorkers: mode === 'public' ? 'block' : 'allow' });
    if (mode === 'public') await guardPublic(ctx, { approved: new Set(['app.test']), f });
    const p = await ctx.newPage(); await p.goto('https://app.test/');
    await p.evaluate(`(()=>{try{const r=${js.startsWith('for') ? `(()=>{${js}})()` : js};r&&r.catch&&r.catch(()=>{})}catch(e){}})()`).catch(() => {});
    await sleep(name === 'webrtc' || name === 'webtransport' || name === 'serviceworker' ? 3000 : 900);
    (table[name] ??= {})[key] = F.raw + F.udp.length ? `REACHED tcp=${F.raw} udp=${F.udp.length}` : f?.log.some(l => l.startsWith('403')) ? 'refused by filter' : 'nothing';
    await ctx.close();
  }
  await b.close(); await sleep(500); f?.close();
  const n = readNetlog(nl); const filt = f ? `127.0.0.1:${f.port}` : '';
  table['~netlog tcp not via filter'] = { ...table['~netlog tcp not via filter'], [key]: n.tcp.filter(a => a !== filt).join(' ') || '-' };
  table['~netlog early name'] = { ...table['~netlog early name'], [key]: n.early.join(' ').slice(0, 200) || '-' };
  table['~netlog udp'] = { ...table['~netlog udp'], [key]: n.udp.length + ' sockets sent' };
  table['~netlog names'] = { ...table['~netlog names'], [key]: n.dns.join(' ').slice(0, 160) || '-' };
}
for (const [n, r] of Object.entries(table)) console.log(n.padEnd(28), Object.entries(r).map(([k, v]) => `${k}: ${v}`).join('  |  '));
A.close(); F.close(); process.exit(0);
