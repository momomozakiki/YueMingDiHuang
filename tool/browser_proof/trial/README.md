# Trial code of the 12 browser proofs

**This is not part of the app.** It is the code behind
[the results of 25 Dec 2026](../../../docs/findings/2026-12-25-browser-proofs.md), kept so that later
steps can run the same attacks on the real code. It is written to try things out quickly: don't copy
it into the app as it is.

It uses pretend sites on this PC only (`app.test`, `forbidden.test` and so on). Every password, cookie
and token in it is made up.

## Before the first run

You need Windows, Chrome and Edge, Node.js 20 or later, and the project's Flutter in
`~/fvm/versions/3.50.4`. In Git Bash, in this folder:

```bash
npm ci --ignore-scripts

# A pretend certificate, for the pretend sites only. Never commit it.
MSYS_NO_PATHCONV=1 openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
  -keyout key.pem -out cert.pem -days 7 -subj "/CN=pretend.test" \
  -addext "subjectAltName=DNS:app.test,DNS:cdn.test,DNS:forbidden.test,DNS:other.test,DNS:sso.test,DNS:www.app.test,IP:127.0.0.1"
openssl x509 -in cert.pem -pubkey -noout | openssl pkey -pubin -outform der \
  | openssl dgst -sha256 -binary | openssl base64 > spki.txt
```

Nothing is added to Windows' own list of trusted certificates.

## Running a proof

Browser windows open off the screen and close by themselves. **Don't type while a proof runs:** a window
that you can't see may still take what you type.

That is also a point for the real browser. On 25 Dec 2026 one run of `p2to11.mjs` saw a key press (`i`)
that the helper didn't send. Three more runs saw none, and 40 fills in a separate test pressed no key, so
it most likely came from the keyboard. The agent's window must not take the keyboard when it opens.

| Command | Proofs |
|---|---|
| `node p1_reach.mjs` or `node p1_reach.mjs msedge` | 1: ways round the filter |
| `node p1_names.mjs` | 1: early name lookups |
| `node p2to11.mjs` | 2, 3, 8, 10, 11 |
| `node p4_5_7.mjs` | 4, 5, 7. It compares fingerprints of your saved keys files, and doesn't change or show them |
| `node p6_crash.mjs` | 6. It ends only the programs that it started. Add `frozen` for the frozen helper |
| `node p7_user.mjs` | 7: no Windows sign-in |
| `node p9_sandbox.mjs` | 9: Chrome's sandbox |
| `node p12_hold.mjs` | 12: what sends a change is held |
| `node p12_count.mjs` | 12: how often it would ask |

## The other files

- `lib.mjs`: the pretend sites, the trial filter and the start of the browser.
- `helper.mjs`: the trial helper with the five tools.
- `studio.dart`: plays the studio, with the Windows job that ends everything together.
- `vault.dart`: the trial vault.
- `look.mjs`: shows what Playwright gives back for a page, passwords included.
