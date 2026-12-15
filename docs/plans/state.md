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
| 1a | Graph model in dihuang_core | done |
| 1r | Interaction research: features from other node editors, tested | next |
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
- CI: the first run failed because `dart format` had not been re-run on three files; fixed and
  `tool/check.sh` added. Second run green on both jobs, including the Windows release build.
  Merged as PR #1 on 15 Dec 2026.

### Stage 1a: Graph model in dihuang_core

Goal: a pure-Dart graph model that the canvas, undo, tools and MCP will all share.

- [x] Node types (sockets with types, settings with kind, default and limits) in a registry.
- [x] Nodes, links and graphs with stable string ids made by the core and never reused.
- [x] Link rules: an input takes one link; output to many; types match or one side is `any`;
      no self link; a broken rule returns a structured problem, not only an exception.
- [x] Every change is a command with a JSON form (name plus arguments).
- [x] Batches apply all or nothing, undo as one step and carry an author.
- [x] Undo and redo with a history size that is a setting (default 200).
- [x] An event stream with sequence numbers for every change.
- [x] Graph file JSON (format name, version 1, nodes, links, view) with a reserved
      sub-graph field; unknown node types kept as missing nodes; broken links kept and
      reported; a newer version refused with a message.
- [x] Settings model: each setting has a default, limits, a group (ordinary or safety),
      who changed it and a reset.
- [x] Tests for every point above; analyze clean.

Proof (15 Dec 2026, Dart 3.14.3): `dart test` in dihuang_core, 57 passed;
`dart analyze --fatal-infos` no issues; `tool/check.sh` passes. Where each point is proven:
- Types and registry: `model_test.dart` "node types".
- Ids: `model_test.dart` "ids" (a deleted id is not handed out again, also after save and reload;
  a refused add uses up no id, `commands_test.dart`).
- Link rules: `model_test.dart` "link rules", 9 tests (replace and undo, fan-out, type mismatch,
  `any` both ways, self link, unknown node or socket as problems, problem JSON).
- Commands: `commands_test.dart` (all 8 commands round-trip through JSON; unknown name refused).
- Batches: `editor_test.dart` "batches" (a batch whose third command fails leaves the saved file
  identical; one undo and one redo per batch, same ids back; author in the event).
- Undo: `editor_test.dart` "undo and redo" (205 steps keep the newest 200; limit 20 to 2,000;
  every command type undone and redone back to the exact graph).
- Events: `editor_test.dart` "events" (sequence 1 to 5 across edit, undo, redo; none when refused).
- File: `graph_file_test.dart`, 11 tests (save, load, save gives the same text; sub-graph field kept;
  missing type kept and saved unchanged; newer version refused with "Update the app").
- Settings: `settings_test.dart`, 11 tests (limits; agent tightens safety directly, loosening needs a
  proposal only the owner approves; log with who, when, from and to; reset; bad saved values skipped).

What changed from the plan, and why:
- A link in a file that points to a node not in the file, or a second link into one input, is
  dropped and reported: it has no end to draw. A link that only breaks a type rule is kept.
- Undo does not wind the id counters back, so ids stay unused for good; a refused batch does
  wind them back, because no one saw those ids.
- Files list nodes and links in the order they were made. Drawing order (bring to front) is
  decided in 1c; if it needs saving, it becomes its own field.
- `editor.undo_steps` is the first entry in `coreSettings`; each later stage adds its own.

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
