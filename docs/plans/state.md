# Stage plan and progress

The order of record for YueMingDiHuang. Each stage has a goal with points that
must all be proven by a test or a recorded check before the next stage starts.
After each stage, later stages are adjusted here if what was learned calls for it.

The full plan (reasons, comparisons, connection shape, limits): the private plan
document "YueMingDiHuang: node canvas plan" (ask for the link).

## Working rules

- Work goes stage by stage. A stage is done only when every point of its goal is
  ticked and the proof is written under "Proof".
- A point that can't be proven stops the stage; it is reported, not assumed.
- Anything that costs money (any DeepSeek call) waits for the owner's yes.
- Each stage is a pull request into `main`. Once every goal point is proven and CI is green,
  it is merged and the next stage branches from the new `main` (owner's instruction, 15 Dec 2026).
  A stage with red CI or an unproven point is never merged.
- Every limit has a default and can be changed (see [settings](../settings.md)).
- Before every push, `bash tool/check.sh` runs the same checks as CI on this machine.
  (Added after stage 0's first CI run failed on formatting that hadn't been re-run.)

## Decisions (15 Dec 2026)

See [decisions/0001-starting-choices.md](../decisions/0001-starting-choices.md):
MIT licence; left drag on empty canvas pans and Ctrl+drag draws a selection box;
a connection is its own node; a light process.

## Stages

| Stage | Name | Status |
|:-|:-|:-|
| 0 | Repository skeleton | done |
| 1a | Graph model in dihuang_core | next |
| 1r | Interaction research: features from other node editors, tested | queued |
| 1b | Canvas viewport: grid, pan, zoom | queued |
| 1c | Nodes: draw, sockets, settings widgets, select, move, delete | queued |
| 1d | Links: drag to connect, type check, re-route, delete | queued |
| 1e | Add-node menu, keys, copy and paste, save and load, Settings page | queued |
| 2 | Connections: DeepSeek, Ollama, SGLang | queued |
| 3 | One agent that runs | queued |
| 4 | Tools layer and MCP server | queued |
| 5 | Builder agent node | queued |
| 6 | Canvas inside a canvas | queued |
| 7 | Dashboard | queued |
| 8 | Plug into YuemingSGLang | queued |
| 9 | Multi-agent runs | queued |

### Stage 0: Repository skeleton

Goal: an empty but working repository that every later stage builds on.

- [x] MIT licence, README, .gitignore that keeps keys and environment files out.
- [x] `packages/dihuang_core` (pure Dart), `packages/yueming_dihuang` (Flutter),
      `apps/dihuang_studio` (Flutter, Windows), wired by path dependencies.
- [x] Lint rules on every project; `analyze --fatal-infos` clean.
- [x] Guard tests: no Flutter in dihuang_core; no engine name in package code;
      no import of another package's `src/`. Each guard shown to fail on a planted violation.
- [x] Secret scan that fails on a planted key and passes on the clean tree.
- [x] CI on every pull request and push to main: secret scan, format, analyze and tests
      for all three projects, plus a Windows release build of the studio app.
- [x] This stage list with a goal per stage, and the settings table.

Proof (15 Dec 2026, Flutter 3.50.3, Dart 3.14.3, Linux):
- dihuang_core: `dart analyze --fatal-infos` no issues; `dart test` 5 passed.
- yueming_dihuang: `flutter analyze --fatal-infos` no issues; `flutter test` 1 passed.
- dihuang_studio: `flutter analyze --fatal-infos` no issues; `flutter test` 1 passed.
- Guards: with an engine name in package code, a `src/` import from the app and a
  Flutter import in dihuang_core planted, the guard file reported 3 failures; removed, all pass.
- Secret scan: a planted `DEEPSEEK_API_KEY=...` line failed the scan with its file and line; clean tree passes.
- CI: result is linked in the pull request. The Windows build runs only in CI (no Windows here).

### Stage 1a: Graph model in dihuang_core

Goal: a pure-Dart graph model that the canvas, undo, tools and MCP will all share.

- [ ] Node types (sockets with types, settings with kind, default and limits) in a registry.
- [ ] Nodes, links and graphs with stable string ids made by the core and never reused.
- [ ] Link rules: an input takes one link; output to many; types match or one side is `any`;
      no self link; a broken rule returns a structured problem, not only an exception.
- [ ] Every change is a command with a JSON form (name plus arguments).
- [ ] Batches apply all or nothing, undo as one step and carry an author.
- [ ] Undo and redo with a history size that is a setting (default 200).
- [ ] An event stream with sequence numbers for every change.
- [ ] Graph file JSON (format name, version 1, nodes, links, view) with a reserved
      sub-graph field; unknown node types kept as missing nodes; broken links kept and
      reported; a newer version refused with a message.
- [ ] Settings model: each setting has a default, limits, a group (ordinary or safety),
      who changed it and a reset.
- [ ] Tests for every point above; analyze clean.

### Stage 1r: Interaction research

Goal: pick each canvas behaviour from what real node editors do, tested, not assumed.

- [ ] For each core feature (pan, zoom, select, box select, move, link, re-route, delete link,
      add-node menu, search, drop link on empty space, copy and paste, undo, groups,
      reroute points, minimap, snap), record how ComfyUI, litegraph, React Flow (xyflow),
      Rete.js, Node-RED, Blender and n8n do it, from their public demos or docs.
- [ ] Each behaviour that was tried by hand in a public demo is marked "tried";
      one only read in docs is marked "docs".
- [ ] One chosen behaviour per feature, with the reason, in `docs/research/feature-comparison.md`.
- [ ] Stages 1b to 1e adjusted to the chosen behaviours.
- [ ] Behaviours and ideas only: no code, names, icons or exact look copied from GPL sources.

### Stage 1b: Canvas viewport

Goal: a grid you can move around smoothly.

- [ ] Grid with minor and major lines that thin out when zoomed far out.
- [ ] Pan by left drag on empty canvas, middle drag and Space+drag; precision-touchpad pan.
- [ ] Zoom around the cursor, limits from settings (default 10% to 300%), reset and fit.
- [ ] Screen-to-canvas maths in pure Dart, unit tested; gestures widget tested.

### Stage 1c: Nodes

Goal: nodes you can place, select, move and delete.

- [ ] Title bar, input sockets left, outputs right, settings widgets in the body, collapse.
- [ ] Click, Shift+click and Ctrl+drag box select; move the selection; Delete removes it.
- [ ] Fixed layout sizes so socket positions are computed in pure Dart.
- [ ] Only nodes on screen are built; 200 nodes measured.
- [ ] Every action goes through core commands and can be undone; widget tests.

### Stage 1d: Links

Goal: links that are easy to make and fix.

- [ ] Drag from a socket with a live curved preview; sockets that can't accept dim.
- [ ] Drop on a used input replaces its link; drag off a connected input re-routes it.
- [ ] Select and delete a link; links coloured by socket type.
- [ ] Widget tests for every link case.

### Stage 1e: Menus, keys, files, Settings

Goal: a usable editor in the studio app.

- [ ] Double-click search, right-click menu by category, drop link on empty space opens a filtered search.
- [ ] Keys: undo, redo, copy, paste, select all, delete, save, open.
- [ ] Save and load graph files; autosave (setting, default 30 s).
- [ ] Settings page listing every setting with default, group, reset and change log.
- [ ] You can build, save and reopen a small graph in the Windows app.

### Stage 2: Connections

Goal: pick DeepSeek, Ollama or SGLang as a connection and swap it in one move.

- [ ] Connection shape matching YuemingSGLang's Binding fields; library stored outside graphs.
- [ ] Presets for the three engines in `presets/connections/`, no keys.
- [ ] Key looked up by name at call time only; never shown, stored or logged.
- [ ] Test connection lists models; tested against a fake local server.
- [ ] Connection node with a `connection` output socket.

### Stage 3: One agent that runs

Goal: Prompt, Agent and Output nodes that run one chat.

- [ ] Run on local Ollama or SGLang with the reply streamed into the Output node.
- [ ] Runs that cost money or send data off the PC ask first.
- [ ] Time limit and retries from settings.

### Stages 4 to 9

Tools layer and MCP server (4), builder agent node (5), canvas inside a canvas (6),
dashboard (7), plug into YuemingSGLang (8) and multi-agent runs (9). Their goals are
written in full when stage 3 is done, using what the earlier stages taught.
