import { launch } from './lib.mjs';
const b = await launch(); const p = await b.newPage();
await p.setContent(`<title>t</title><h1>Hi</h1><form action="/go"><input name=u value="me@x"><input type=password value="PwSecret1"><input autocomplete="cc-number" value="4111111111111111"><textarea>note</textarea><select><option>A<option selected>B</select><div contenteditable>editable text</div><button>OK</button></form><a href="/x?id=1">Link</a><details><summary>More</summary>x</details><iframe srcdoc="<button>In</button><input value=framed>"></iframe>`);
await p.waitForTimeout(500);
console.log(await p.ariaSnapshot({ mode: 'ai' })); console.log(JSON.stringify(await p.ariaSnapshotJSON({ mode: 'ai' })).slice(0, 2600)); console.log(typeof p.getByRef);
await b.close();
