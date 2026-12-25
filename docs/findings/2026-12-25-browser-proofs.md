# Browser tool: results of the 12 proofs (step 0)

Date: 25 Dec 2026. Windows 11 Home, Chrome 159.0.8154.113, Edge 159.0.4402.78, `playwright-core`
1.66.1, Node.js 24.21.0, Dart 3.14.4 from the project's Flutter 3.50.4. Pretend sites and accounts
only, with a trial helper and a trial filter. **None of this is product code**: each proof runs again
on the real code in the step that builds that part.

## Results

| # | Proof | Result | What was seen |
|---|---|---|---|
| 1 | Nothing gets round the filter | PASS, after a fix | 24 ways tried, on Chrome and Edge. With an approved list only, none reached the forbidden server. The network log shows no direct TCP, no UDP sent and no DNS query |
| 2 | Secrets stay out of answers and files | PASS, after a fix | 4 planted secrets, plain and encoded. None in any answer, error, log, temp or crash file |
| 3 | A tool that isn't offered | PASS | Refused by name, also with odd messages |
| 4 | Vault files | PASS | 1 KB to 5 MB come back identical. A damaged file is reported and kept. The saved keys files didn't change |
| 5 | Sign-ins survive a restart | PASS, with a point to build | Changing cookie, parent-domain cookie and IndexedDB: 3 restarts each. A separate sign-in site works until it runs out |
| 6 | Nothing is left after a crash | PASS | Studio, helper, browser and page ended in turn. No Chrome after 10 seconds, no secret on disk |
| 7 | Installed Chrome and Edge | PASS | Both work and give no Windows sign-in. A control browser that may give one did |
| 8 | A button that changes after the question | PASS | Name, form, address, cover, twin and link changes are all refused. A changed hidden script is not noticed |
| 9 | Chrome's sandbox inside the job | PASS | `chrome://sandbox` reads the same as without the job, in both browsers |
| 10 | Others can't use the filter | PASS | No password, a wrong password and a web page were refused |
| 11 | What a person types | PASS | Password, card, code and 3 other fields all read "[filled]", also where the page repeats one |
| 12 | Hold what sends a change | PASS for safety, a choice is left | 15 tricks on Chrome and Edge, none got through without a yes. See "How often it asks" |

## What the proofs changed

- **WebRTC did leak at first.** `--force-webrtc-ip-handling-policy` does nothing in Chrome 159. The
  switch that works is `--webrtc-ip-handling-policy=disable_non_proxied_udp`. An unknown switch gives
  no error, so the check at every start must include WebRTC.
- **Playwright really leaves the sandbox off** by default: every page process then reads "Not Sandboxed".
- **Playwright really returns typed passwords** in the page text.
- **Secrets first leaked through the description of a button**, which is made for the question window
  and the log. Everything that leaves the helper must pass one cleaner, not only page text.
- **The Windows job is needed for one case:** a frozen helper and a crashed studio left 8 Chrome
  programs open without it, and none with it. In every other crash Chrome ended by itself.
- **Holding requests needs `Fetch.enable` on the whole browser** (`browser.newBrowserCDPSession()`).
  Playwright's `route` missed a request sent while leaving the page, and let a change reach a site that
  refuses it. A pause for each page missed a form that opens a new window.
- **A crash leaves an empty profile folder** in the temp folder. The studio should clear its own at start.
- **A sign-in that ran out shows a Chrome error page,** as the other sign-in site is blocked. The studio
  must say "Sign in again" itself.

## How often it asks

Questions in 10 harmless actions, in five made-up apps. Real sites will differ.

| App | Ask every time | Same kind once a run |
|---|---|---|
| Plain forms | 0 | 0 |
| Issue tracker | 5 | 2 |
| Web shop | 8 | 4 |
| Mail where every read is a POST | 12 | 6 |
| Project board with GraphQL | 10 | 1 |

**"Same kind once a run" isn't safe everywhere.** The plan allows it, but some sites send everything to
one address, such as `/graphql`. There, one yes for a harmless read would also allow a later delete.
On such an address each question must stand alone, or the studio must be able to tell the changes apart.

## Not proven

- Real websites and real accounts. No real site was signed in to.
- Proofs 2, 3, 5, 6, 8, 10 and 11 on Edge: they ran on Chrome only.
- 13 temp files were locked while the browser was open and couldn't be read. After it ended none was.
- Memory, the Windows page file and hibernation.
- Changes sent over a WebSocket or by a plain link are not held, as the plan says.
- On public sites a page can still reach any public address that it asks for, as the plan says.
