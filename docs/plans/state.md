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
- Since 24 Dec 2026 the workflows start only by hand, so nothing here uses GitHub minutes
  without the owner choosing to. The checks run with `bash tool/check.sh` before every push
  instead, and the proof says where they ran. Where a line below says CI ran on every pull
  request or push, that was true when it was written.
- From the chat work on (24 Dec 2026), each step is a draft pull request that waits for the
  owner's yes before it is merged.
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
| 1r | Interaction research: features from other node editors, tested | done |
| 1b | Canvas viewport: grid, pan, zoom | done |
| 1c | Nodes: draw, sockets, settings widgets, select, move, delete | done |
| 1d | Links: drag to connect, type check, re-route, delete | done |
| 1e | Canvas tools: add-node menus, node library, copy and paste, groups, minimap | done |
| 1f | Files and Settings page: save, open, recovery copy, every setting in one place | done |
| 2a | Connection core: record, library, model list test, presets | done |
| 2b | Connections in the studio: page, node, one-pick swap | done |
| 3a | Run core: chat call, run engine, asking first, run settings | done |
| 3b | Runs in the studio: Prompt, Agent and Output nodes, Run and Stop | done |
| 4 | Tools layer and MCP server | done |
| 5 | Builder agent node | done |
| 6 | Canvas inside a canvas | done |
| 7 | Dashboard | done |
| 8 | Plug into YuemingSGLang | done |
| 9 | Multi-agent runs | queued |
| Chat 1 | Canvas borders that can be dragged | built, waits for the owner's yes |
| Chat 2a | Connections page, kept keys and Test | built, waits for the owner's yes |
| Chat 2b | Model settings sent with each message | built, waits for the owner's yes |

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

Merged as PR #2 on 15 Dec 2026 with both CI jobs green.

### Stage 1r: Interaction research

Goal: pick each canvas behaviour from what real node editors do, tested, not assumed.

- [x] For each core feature (pan, zoom, select, box select, move, link, re-route, delete link,
      add-node menu, search, drop link on empty space, copy and paste, undo, groups,
      reroute points, minimap, snap), record how ComfyUI, litegraph, React Flow (xyflow),
      Rete.js, Node-RED, Blender and n8n do it, from their public demos or docs.
- [x] Each behaviour that was tried by hand in a public demo is marked "tried";
      one only read in docs is marked "docs".
- [x] One chosen behaviour per feature, with the reason, in `docs/research/feature-comparison.md`.
- [x] Stages 1b to 1e adjusted to the chosen behaviours.
- [x] Behaviours and ideas only: no code, names, icons or exact look copied from GPL sources.

Proof (15 Dec 2026): `docs/research/feature-comparison.md`, 17 features. Tried by hand in React
Flow's public demos: dragging a node moves and selects it; Backspace deletes a selected node; the
zoom, fit and minimap controls are shown. Everything else is marked docs or not found, with the
reason it could not be tried (no public demo, or a canvas-drawn editor this browser can't drive).
litegraph's only demo link came from a fork's page, not a search, so it was not opened; ComfyUI's
own docs cover the same behaviours. Rete.js docs don't describe its gestures, so it is left out.

What changed in later stages: link reroute points become data on the link (1d, a small core
change); drop-on-empty opens a filtered search (1d, was 1e); click-then-click linking, Ctrl+right-drag
cut, arrow-key nudge, Ctrl+D, Ctrl+Shift+V, groups and the minimap are added; each chosen
behaviour gets a widget test in the stage that builds it.

### Stage 1b: Canvas viewport

Goal: a grid you can move around smoothly.

- [x] Grid with minor and major lines that thin out when zoomed far out.
- [x] Pan: left drag on empty canvas, middle drag, Space+drag, touchpad two-finger scroll.
- [x] Zoom around the pointer with the wheel, pinch or Ctrl+wheel; + and - zoom, 0 is 100%,
      `.` fits; 1.1 per step and 10% to 300% are settings.
- [x] Setting for the design-tool style: left drag selects, wheel pans, Ctrl+wheel zooms.
- [x] Screen-to-canvas maths in pure Dart, unit tested; every gesture above widget tested.

Proof:

- Maths: `CanvasViewport`, `CanvasRect`, `GridLevel` and `CanvasPrefs` in
  `packages/dihuang_core/lib/src/viewport.dart`; 19 tests in `test/viewport_test.dart`
  (round trips at many zooms, zoom keeps the point under the pointer still, clamping, n steps in
  and out come back, fit, grid thinning with no crowding and a smooth fade, settings defaults,
  refusals, and an agent changing an ordinary canvas setting).
- Widget: `NodeCanvas`, `CanvasController`, `GridPainter` in `packages/yueming_dihuang`;
  23 widget tests in `test/node_canvas_test.dart`, one per gesture: left, middle, Ctrl, touch and
  touchpad pans; wheel, limits, touchpad pinch, touch pinch, keys, Ctrl+keys left alone, fit on an
  empty canvas; the zoom buttons, and a press on a button not panning; the design-tool style
  (left drag, Space and middle drag, wheel, Shift+wheel, Ctrl+wheel); settings driving step and
  range; grid line counts at 100% and 10%; grab and grabbing cursors.
- Studio app opens on the canvas; its test pans and zooms it.
- Looked at rendered images of the canvas at 100%, 30% and 250%: lines evenly spaced, every fifth
  brighter, minor lines fainter when zoomed out.

Plan changes from 1b:

- The core class is `CanvasViewport` (Flutter already has a `Viewport`). `pan` in the saved view
  is the screen position of the canvas origin: `screen = canvas * zoom + pan`.
- Fit never zooms above 100%, so a tiny graph is not blown up; an empty canvas fits to 100% at
  the origin.
- Scroll events from a touchpad pan, like its pan-zoom events, so two-finger scroll never zooms.
- Settings keys: `canvas.zoom_min`, `canvas.zoom_max` (percent), `canvas.zoom_step`,
  `canvas.grid_spacing`, `canvas.drag_style` (`pan` or `select`).
- To check on a real Windows PC (tests cannot show these): one wheel event per notch, and whether
  the touchpad sends pan-zoom events (Flutter's docs say precision touchpads do). If a notch sends
  several events, zoom will be faster than one step and the step will be scaled by distance.

### Stage 1c: Nodes

Goal: nodes you can place, select, move and delete.

- [x] Title bar, input sockets left, outputs right, settings widgets in the body; collapse with
      Alt+C or the title-bar arrow.
- [x] Click selects; Ctrl+click or Shift+click adds or removes; Ctrl+A all; Esc clears.
- [x] Ctrl+drag or Shift+drag on empty canvas draws a box (Shift adds); a node is picked when
      the box touches it.
- [x] Drag by title or empty body moves every selected node as one undo step; arrow keys nudge
      by a grid step (Shift: ten); a moved node comes to the front; Shift while dragging snaps.
- [x] Delete or Backspace removes the selection with its links.
- [x] Fixed layout sizes so socket positions are computed in pure Dart.
- [x] Only nodes on screen are built; 200 nodes measured.
- [x] Every action goes through core commands and can be undone; widget tests for each gesture.

Proof:

- Layout: `NodeMetrics`, `NodeLayout`, `layoutGraph`, `nodeAt`, `nodesTouching`, `snapToGrid`
  in `packages/dihuang_core/lib/src/node_layout.dart`; 11 tests in `test/node_layout_test.dart`
  (sizes, multiline rows, socket centres, collapsed size and sockets, unknown type, which part a
  point is on, topmost wins, box touching, bounds, snapping, the new settings).
- Widget: `NodeView`, `NodesPainter` and the rewritten `CanvasController` and `NodeCanvas`;
  36 widget tests in `test/node_gestures_test.dart`: drawing and the socket dot on the spot the
  core computes; click, replace, Ctrl and Shift add and remove, empty click, Esc, Ctrl+A, the
  Ctrl box live and cleared, the Shift box adding, the select-style box; title and body drag with
  undo, node following the pointer before drop, many nodes as one undo step, bring to front,
  Shift snap, always-snap, half distance at 200%, touch drag; arrow nudge and Shift ten with
  undo; Delete with links and undo, Backspace; Alt+C and the arrow; Ctrl+Z, Ctrl+Y,
  Ctrl+Shift+Z; number arrows clamp and undo, choice, toggle, typing in a text field, Backspace
  in a field not deleting the node, click away to send, a typed number clamped; culling and the
  200-node measure; plain boxes below 50% and at detail zoom 0 never; dragging a setting row when
  zoomed out moves the node; the node warning; fit.
- Measured (debug test run, so a release build is faster): 200 nodes, 12 built at 100%; panning
  with all 200 on screen as plain boxes about 4 ms a frame; the heaviest full view (42 number
  nodes at 51%) about 20 ms a frame. 1,000 nodes as boxes measured 3 to 5 ms a frame.
- Studio app opens on a demo graph (Text, Number, Show); its test moves a node.

Plan changes from 1c:

- With 200 full nodes on screen, panning took 330 to 730 ms a frame. Below `canvas.detail_zoom`
  (default 50%) nodes are drawn as plain boxes in one picture, as litegraph does when zoomed out;
  0 keeps full nodes always. Dragging still works on boxes; settings can't be edited until zoomed
  in.
- Text fields are plain text until clicked, so a node costs little to show.
- Keys go to the canvas only while it has focus, so typing in a field never deletes a node.
- Selection and drawing order are view state, not saved in the file. Ctrl+Z, Ctrl+Y and
  Ctrl+Shift+Z came early, in 1c; 1e keeps the rest of the keys.
- A touch drag on a node moves it; on empty canvas it pans; two fingers pinch.
- New settings: `canvas.snap_always`, `canvas.nodes_warning` (500), `canvas.detail_zoom` (50%).

### Stage 1d: Links

Goal: links that are easy to make and fix.

- [x] Drag from output to input or input to output with a live curved preview; click one socket
      then another also links; snaps to a fitting socket within 20 px; sockets that can't take it fade.
- [x] Drop on a used input replaces its link; drag a link's input end elsewhere or into space to
      move or detach it; Ctrl+drag from an output moves all its links.
- [x] Drop on empty canvas opens the add-node search filtered to fitting types; the picked node
      appears there, already linked; Esc cancels.
- [x] Click a link to select it, Delete removes it; a × shows at the middle of a hovered link;
      Ctrl+right-drag across links cuts them.
- [x] Reroute points stored on the link (core: `Link.via`, a command to add, move and remove
      points; file format keeps them): Alt+click on a link adds one, drag moves it.
- [x] Links coloured by socket type; widget tests for every link case.

Proof:

- Core: `Link.via`, `SetLinkVia`, `AddLink(via:)`, `Graph.nextNodeId`, and
  `packages/dihuang_core/lib/src/link_geometry.dart` (curves, sampled paths, distance, middle,
  crossing, socket hits, which sockets a link may join, types that fit a dropped link, link and
  cut hit tests); 16 tests in `test/link_geometry_test.dart`, including reroute points saved in
  the file and undone, commands round-tripping as JSON, deleting a node and undoing keeping its
  links' points, adding and linking a node as one undo step, and the snap setting.
- Widget: `LinksPainter`, `LinkOverlayPainter`, `NodeSearch` and the link part of
  `CanvasController` and `NodeCanvas`; 24 widget tests in `test/link_gestures_test.dart`: drag
  output to input with one undo step and the fading count, input to output, snap at 15 px but not
  25 px and then at 25 px with the setting at 30, wrong type refused, click then click, cancel by
  click and Esc, the clicked link following the mouse, touch, collapsed node; replace a used
  input, pick up and move or detach, drop back unchanged, Ctrl+drag moving all links, links
  following a dragged node; search filtered and adding a linked node at the drop point with one
  undo, typing and Enter from an input, click outside closing it; pick and Delete, picking a node
  instead, the × deleting, Ctrl+right cut; reroute add, move, remove with undo, a moved link
  keeping its points; 200 links drawn.
- Measured (debug test run): 400 nodes and 200 links, all on screen as boxes, pan about 6 to
  8 ms a frame; moving the mouse (which looks for the link under it) under 1 ms.
- Looked at rendered images: links curve out of outputs and into inputs in their socket colour,
  the picked link is gold; while dragging, non-fitting sockets darken and the target gets a ring;
  the search opens at the drop point.
- Studio demo graph now has two links.

Plan changes from 1d:

- One command, `set_link_via`, replaces a link's whole list of reroute points; adding, moving
  and removing a point are each one such command, so each is one undo step.
- A collapsed node's sockets can't be grabbed or dropped on (the arrow needs the room); its
  links still draw to its title bar. Open it to link.
- A picked-up link dropped in space is taken off; a Ctrl+drag move dropped in space changes
  nothing; a new link dropped in space opens the search.
- New setting `canvas.link_snap` (20 px, 0 to 60); grabbing a socket always allows 10 px.
- The add-node search built here (`NodeSearch`) is the one 1e opens with double-click and the
  right-click menu.

### Stage 1e: Canvas tools

Goal: everything you need to build a graph on the canvas, without menus you have to hunt for.
(Split from the old 1e so each review stays small; files and the Settings page moved to 1f.)

- [x] Double-click on empty canvas opens the search at the pointer; right-click on empty canvas
      opens the same search sorted by category with headings; a node library panel lists every
      type by category with a short description, and a click adds the node mid-view.
- [x] Right-click on a node opens its menu: copy, duplicate, collapse, group, delete.
- [x] Keys: Ctrl+C, Ctrl+X, Ctrl+V at the pointer; Ctrl+Shift+V also keeps links coming in;
      Ctrl+D. The clipboard holds graph JSON; when it holds something else or can't be read, the
      last copy on the canvas is pasted.
- [x] Ctrl+G puts a titled group box around the selection; dragging the title moves the group and
      the nodes inside (Shift snaps); the corner resizes; double-click renames; Delete removes the
      group and keeps its nodes. Groups are saved in the file and undo as one step each.
- [x] Minimap in a corner, on by default (`canvas.minimap`), click and drag to move the view.

Proof:

- Core: `Group` with `AddGroup`, `SetGroup` and `RemoveItems(groups:)` (all undoable, saved in
  the file, refused with `bad_box` or `no_group`); `clip.dart` (copy, read, plan a paste with
  predicted ids, links between copied nodes and, by choice, links coming in; nodes in a group;
  the box around nodes); `NodeType.description`; the `canvas.minimap` setting. 10 new tests in
  `test/clip_group_test.dart`, 113 core tests in all.
- Widget: `GroupsPainter`, `Minimap`, `NodeLibrary`, the grouped `NodeSearch`, and the add, copy,
  paste and group parts of `CanvasController` and `NodeCanvas`. 21 tests in
  `test/canvas_tools_test.dart`: double-click search and adding with one undo, slow clicks and a
  double-click on a node opening nothing, right-click headings and order, filtering with the
  description shown, Enter adding at the click; panel adds not stacking; node menu duplicate,
  collapse and delete, closing by Esc or click with no change; copy and paste at the mouse with
  links and one undo, Ctrl+Shift+V keeping the incoming link, fallback to the last copy for other
  text and a refused clipboard, cut and paste back, Ctrl+D; group box size, title drag with one
  undo, Shift snapping, corner resize with the smallest size, rename and Esc, Delete keeping
  nodes, a click in the group body panning; minimap place and click-to-centre maths, hidden by
  the setting and for an empty graph; library categories, descriptions, folding, filter, pick.
  All 104 widget tests pass (83 earlier ones unchanged, apart from test clicks now waiting out
  the double-click time and the minimap off unless a test turns it on).
- Studio: the library panel on the left with a Hide nodes button; a test adds a node from it.
- Looked at rendered images: a gold-bordered group with its title behind its nodes and a resize
  mark; the right-click search with category headings and the description line; the node menu
  with its shortcut keys; the minimap with groups, nodes and the view box.

Plan changes from 1e:

- 1e split into 1e (canvas tools) and 1f (files and Settings page).
- A group carries the nodes whose middle is inside it when its title is dragged; a click inside
  the body acts as empty canvas, so you can still pan and box-select there.
- Right-click opens on release, as menus do on Windows; Ctrl+right drag still cuts links.

### Stage 1f: Files and Settings page

Goal: build a graph, save it, close the app and open it again, with every setting in one place.

- [x] New, Open, Save and Save as (Ctrl+N, Ctrl+O, Ctrl+S, Ctrl+Shift+S, and buttons in the top
      bar), with the file name in the bar and "not saved" while there are changes; before New,
      Open or closing the app with unsaved changes it asks Save, Don't save or Cancel. A file
      that isn't a graph says why and keeps the open graph; problems inside a file are listed and
      the rest opens.
- [x] Recovery copy: 30 s after a change (setting; can be off) the unsaved graph is copied to the
      studio's own folder, never over your file. Saving, New, Open and closing cleanly delete it.
      At the next start it is offered back with Bring it back or Discard.
- [x] Settings page listing every setting by section with its description, value, default,
      limits, Ordinary or Safety mark, a Reset button, agents' proposals to approve or reject, and
      the change log with who and when. Changes apply at once and are saved with the log.
- [ ] Checked on Windows: build, save, close and reopen a small graph. The Windows build passes in
      CI; the round trip by hand is for the owner to try.

Proof:

- Core: `GraphDocument` (path, name, unsaved flag from the editor's change count), recovery copy
  text and reading it back, settings listeners, a settings file with values, the change log (kept
  to `settings.log_entries`) and open proposals, three new settings. 9 new tests in
  `test/document_test.dart`, 122 core tests in all.
- Studio: `storage.dart` (the studio folder, `%LOCALAPPDATA%\YueMingDiHuang` on Windows, files
  written beside the target and then swapped in so a crash never leaves half a file; the system
  open and save dialogs through `file_selector`, BSD licence), `settings_page.dart`, and the top
  bar, recovery bar, keys and close prompt in `main.dart`. 15 new tests in
  `test/studio_files_test.dart`: unsaved mark, first save asking where, later saves in place,
  cancelled dialog, Save as; Ctrl+O; Cancel, Don't save and Save before Open and New; a file that
  isn't a graph; a file with a broken link; the close prompt; recovery copy after 30 s and gone
  after saving, the wait setting and turning it off, Bring it back saving to the old path,
  Discard; saved settings reaching the canvas; every setting on the page, a typed value applied,
  saved and logged, a value out of limits refused, Reset; minimap switch; an agent's proposal
  approved and another rejected.
- Looked at rendered images of the top bar, the recovery bar and the Settings page.

Plan changes from 1f:

- Autosave writes a recovery copy, not your file, so an unfinished change never overwrites a good
  file; this is what the setting now says.
- The canvas stays free of file code, so YuemingSGLang can embed it and keep its own files.

### Stage 2: Connections

Goal: pick DeepSeek, Ollama or SGLang as a connection and swap it in one move.
Split in two after the stage 1f review: 2a is the core (no screens), 2b the screens.

Notes found before starting (15 Dec 2026):
- The guard keeps engine names out of `packages/*/lib`, so the core knows no engine.
  A connection carries how to list its models as data (path, list field, id field),
  and the presets that name engines live with the studio app.
- DeepSeek lists models at `GET https://api.deepseek.com/models` with a Bearer key,
  answer `{"data": [{"id": ...}]}`; its docs today give `deepseek-flash` and
  `deepseek-v4-pro` as ids (api-docs.deepseek.com, list-models page).
- Ollama lists models at `GET /api/tags`, answer `{"models": [{"name": ...}]}` (Ollama API docs).
- SGLang answers `GET /v1/models` the OpenAI way (YuemingSGLang's probe tests use it).

#### Stage 2a: Connection core

- [x] `Connection` record with YuemingSGLang's Binding fields: id (its `endpointRef` rule),
      name, engine, hosted, base URL, model, `credentialRef` (a name only), `maxLabel`
      (local default `secret`, hosted default `public`), `onExceed` (default `block`),
      and how to list models.
- [x] Checks with plain-language problems: bad id, bad key name, base URL with user info,
      path, query or fragment; a hosted connection must use https; a local one must be on
      this machine unless the safety setting `connections.local_any_host` is on.
- [x] A connection file never holds a key: a field that looks like a key, or a value
      shaped like one, is refused when loading, with the reason.
- [x] `ConnectionLibrary` (stored outside graphs): add, change, remove, unique ids,
      save and load as `yueming_dihuang.connections` v1, problems listed, listeners told.
- [x] Model list test against fake local servers for all three answer shapes: lists the
      models; the key is read by name only at call time and sent only over https or to
      this machine; no redirect is followed; time and size limits come from settings
      (`connections.test_seconds`, `connections.answer_kb`).
- [x] Every failure gives a plain message (not running, wrong address, key missing,
      key refused, timed out, not a model list, too big), and no message, problem or
      log line ever holds the key (tested by searching every output for it).
- [x] Presets for DeepSeek, Ollama and SGLang in `apps/dihuang_studio/presets/connections/`,
      no keys, each one loads with no problems.

Proof:

- Core: `connection.dart` (`Connection`, `ModelListSpec`, `ConnectionLibrary`, `DataLabel`,
  `OnExceed`) and `model_list.dart` (`listModels`, `ConnectionLimits`), three new settings.
  24 new tests in `test/connection_test.dart`, 146 core tests in all.
- The model list test runs against fake servers on this machine answering in each shape:
  `{"data": [{"id"}]}` at `/v1/models` and at `/models` with a Bearer key, and
  `{"models": [{"name"}]}` at `/api/tags`. Also tested: key missing, key refused, the key read
  again at every call (changed between calls), no key sent in plain http to another computer,
  a redirect not followed (only one request reached the server), 404, 500, an HTML page, a list
  in the wrong shape, an empty list, nothing running, a server slower than the limit (stopped
  after 1 s), an answer over the size limit.
- Every failure message from those tests is checked for the key. Checked that this check
  works: with the key put into a message on purpose and the scrub turned off, the test failed;
  with `followRedirects` turned on, the redirect test failed.
- Presets: `apps/dihuang_studio/presets/connections/` (bundled as app assets) with 3 tests in
  `test/presets_test.dart`: every file listed and bundled, each loads with no problems, local
  ones pass the this-machine rule, none holds a key, a broken preset is left out.
- The engine-name guard caught "YuemingSGLang" in comments in the core and was fixed by
  rewording, so the core still names no engine.

Not proven here, for the owner to try on Windows: Test against a real Ollama, SGLang and
DeepSeek (the fake servers follow their documented answers; a DeepSeek call waits for the
owner's yes).

#### Stage 2b: Connections in the studio

- [x] Connections page: add from a preset, change, delete, Test shows the models or the
      problem; the model can be picked from the tested list.
- [x] The library is saved in the app's data folder, not in graph files.
- [x] Connection node with a `connection` output socket; its connection setting is a
      picker of library connections, so swapping DeepSeek for Ollama is one pick.
- [x] A graph keeps only the connection's id; opening a graph whose id is missing shows it
      plainly on the node and in a problem, and the graph still opens.

Proof:

- Canvas package: `ConnectionOption`, `CanvasController.connectionOptions`, the connection
  setting control (arrows step through the connections, the name opens the list, an unknown
  id shows as "missing: id") and the connection list on the canvas, with "Manage
  connections" when the app gives `onManageConnections`. 6 new tests in
  `test/connection_picker_test.dart`: none, a name and a missing id shown; one click swaps and
  undo puts it back; the list opens under the row, marks the current one and a pick sets it;
  Escape and a click outside close it unchanged; the empty list says where to add one; new
  connections reach nodes already drawn (shown to fail when the node cache ignores them).
- Core: `connectionNodeType()` (output `connection`, setting "Use") and `missingConnections`.
  2 new tests: the saved graph holds only the id; a missing id is a problem.
- Studio: `connections_page.dart`, `connections.json` in the studio folder, the Connections
  button and the picker's "Manage connections". 7 new tests in `test/connections_test.dart`:
  add from presets (a second Ollama gets `ollama-2`), saved outside graphs and back at the next
  start; Test lists models and a tap picks one; a key that is missing says which variable to
  set; Edit refuses another computer's address and a key pasted as the key name (without
  repeating it); Delete asks first; one click on the canvas swaps DeepSeek for Ollama and the
  graph text holds no address or key name; a graph with a missing connection opens, says so,
  and the node shows it; a connections file with a key in it is reported at start and the key
  is never written back.
- Looked at rendered images of the Connection node with its list open, the Connections page
  after Test, and the Edit dialog.

Not proven here, for the owner to try on Windows: Test against a real Ollama, SGLang and
DeepSeek, and how the page feels.

Plan changes from stage 2:

- Presets live with the studio app (`apps/dihuang_studio/presets/connections/`), because the
  core may not name an engine.
- A key is only a variable name everywhere: in the connection, on the page and in messages.

### Stage 3: One agent that runs

Goal: Prompt, Agent and Output nodes that run one chat. Split like stage 2: 3a is the core
(no screens), 3b the studio.

Notes found before starting (15 Dec 2026):
- DeepSeek takes chat at `POST https://api.deepseek.com/chat/completions` and streams
  server-sent events ending with `data: [DONE]`; thinking comes as `delta.reasoning_content`;
  with `stream_options.include_usage` the counts come on the last content chunk; `max_tokens`
  is 1 to 393,216 (api-docs.deepseek.com, Chat Completions page).
- Ollama takes the same request at `POST /v1/chat/completions` (`max_tokens`, `stream`,
  `stream_options.include_usage` supported; docs.ollama.com, OpenAI compatibility page). Its
  recorded streams name thinking `delta.reasoning`.
- SGLang takes it at `POST /v1/chat/completions`, thinking as `delta.reasoning_content`, the
  counts in a chunk of their own with no choices; an error can be a plain JSON object with a
  top-level `message` (the host app's recorded streams).
- So one OpenAI-style client serves all three. The chat path is data on the connection
  (`chat_path`), like the model list, so the core still names no engine.

#### Stage 3a: Run core

- [x] Chat call: OpenAI-style request (model, messages, stream, usage, `max_tokens`), reply
      streamed in pieces as it arrives, thinking kept apart from the answer, token counts read
      in either place engines send them, a server that answers in one JSON also read.
- [x] Same safety as the model list test: key read by name at call time, sent only over https
      or to this machine, no redirect followed, no message holds the key.
- [x] Plain messages for: no model picked, key missing, key refused, no balance, model or chat
      path not found, busy, server error (with what the server said), cut off, not a chat,
      not running, time limit, stopped. Text that came before a failure is kept.
- [x] Prompt, Agent and Output node types; a run works out the order from the links, checks
      the whole graph first and lists every problem before anything is sent.
- [x] Asking first: a hosted service asks about cost every run (`runs.cost_ask`), text that
      leaves this PC asks the first time per connection (`runs.data_ask`); a no sends nothing.
      A yes lasts while the app is open, for one connection at one address.
- [x] Time limit (`runs.call_seconds`), retries with a growing wait (`runs.retries`, only before
      any reply arrived), output tokens (`runs.max_output_tokens`), and Stop at any point.

Proof:

- Core: `chat.dart` (`streamChat`, `ChatRequest`, `ChatResult`, `StopSignal`), `run.dart`
  (`runGraph`, `planRun`, `RunApprovals`, `RunLimits`, the three node types, five settings),
  `Connection.chatPath` (`chat_path`, default `/v1/chat/completions`; presets updated, DeepSeek's
  is `/chat/completions`). 21 tests in `test/chat_test.dart`, 19 in `test/run_test.dart`,
  187 core tests in all.
- Chat tests run against fake servers on this machine sending each engine's shape: the server
  holds the rest of the reply until the client has the first piece, which proves pieces arrive
  while the reply is still coming. Also: the exact request body, the connection's own chat
  path, the key as a Bearer header and refused when missing, every failure above, the key
  scrubbed from a server message that repeats it, a redirect not followed, a slow reply stopped
  at 1 s with its text kept, Stop ending the call at once.
- Ten streams recorded from real SGLang 0.5.21 and Ollama 0.40.5 by the host app's tests were
  replayed (`DIHUANG_RECORDED_STREAMS`, not copied into this repository): every one read to the
  same answer and thinking text its chunks hold, the token limit and error ones included.
- Run tests: the reply streams into the Output node piece by piece; nodes run in the order
  their inputs need; instructions go as the system message and the output token setting as
  `max_tokens`; five problems in one graph are all listed and nothing is sent; a busy server is
  tried again after 1 s and the run finishes; tries stop at the setting (3 requests with 2
  retries, 1 with 0) and later nodes show why; a refused key is not tried again; a 12 s reply is
  stopped at the 10 s setting with its text kept; Stop during the reply and during a retry wait
  end the run at once.
- Asking first: an engine on this machine never asks; a hosted service asks about cost every
  run and about data once; the looser choices ask once and the stricter one every run; a new
  address asks again; a no sends nothing; a fake engine on this machine's network address (a
  stand-in for another computer, with `connections.local_any_host` on) asked once, then ran
  twice; without that setting another computer is refused before anything is sent. An agent can
  make the three run safety settings stricter but only propose looser ones.
- Checked that the checks work: with the ask skipped, the "a no sends nothing" test failed;
  with a refused key treated as worth retrying, the retry test failed; with `reasoning` not
  read, the recorded Ollama streams failed; with the key scrub off, the scrub test failed.

Not proven here, for the owner to try on Windows: a real chat with Ollama, SGLang and DeepSeek
(a DeepSeek call waits for the owner's yes).

Plan changes from 3a:

- A connection now says where chat goes (`chat_path`); a file without it gets
  `/v1/chat/completions`.
- Data labels (`max_label`, `on_exceed`) are kept on connections but not yet checked against
  prompts; that check comes with the tools layer (stage 4), where text from files and tools
  first enters a run.
- Tool calls in a reply are left for stage 4; the text around them is read.

#### Stage 3b: Runs in the studio

- [x] Prompt, Agent and Output nodes in the studio; a new graph starts as Prompt and
      Connection into Agent into Output.
- [x] Run and Stop in the top bar (and Ctrl+Enter); the reply streams into the Output node,
      thinking shown apart and dimmer.
- [x] Each node shows where it is in the run (waiting, running, done, failed) and a failure
      says why on the node; problems found before the run are listed and point to the node.
- [x] Before a run that may cost money or sends text off this PC, one dialog says which
      connection, where the text goes and why it asks; Cancel sends nothing.
- [x] The five run settings show on the Settings page under Runs.

Proof:

- Core: the result area of a node type with `showsResult` (`NodeLayout.result`,
  `NodePart.result`), and a `chat` parameter on `runGraph` so a host or a test can put in its
  own chat call. 2 new core tests (189 in all).
- Canvas: run states on `CanvasController` (`setRunState`, `clearRunStates`), a mark in each
  node's title bar (waiting, running, done, failed, skipped, stopped), a coloured border while
  running or failed, a note under a node that failed, and `ResultView` in the Output node:
  thinking first in smaller grey italics, then the reply, Copy for the reply only, and it
  follows the end while text streams in unless scrolled up. 7 new tests (117 in all).
- Studio: 10 new tests in `test/run_test.dart` (38 studio tests in all), with a fake chat call
  so nothing leaves the test: the starter graph picks the first saved connection without
  counting as a change; a run on this PC asks nothing, Run turns into Stop, the reply and
  thinking show piece by piece, Done at the end and the file is not marked changed; a paid
  service shows the dialog with its name, address and both reasons, Cancel sends nothing and
  says so, a no is not remembered, cost is asked again on the next run but data is not; with
  no connection picked the problems are listed, nothing is sent, and a click picks the node;
  Stop ends the run where it is; a failed agent shows why on the node, in Output and with a
  Show button; Ctrl+Enter runs, also from inside the prompt box, and sends the text just typed;
  a second Run during a run does nothing; New during a run stops it and drops its late news;
  the five run settings are on the Settings page under Runs.
- Checked that the checks work: with the result area not taking the pointer, the drag test
  failed; with the node cache ignoring run states, 5 run view tests failed; with the prompt
  box not closed before a run, the Ctrl+Enter test sent the old prompt and failed; with the
  dialog skipped, the paid service test failed.
- Looked at pictures of the studio mid-run, at the dialog and with problems listed.

Plan changes from 3b:

- The stage 1 demo nodes stay registered so older files open, but the node library no longer
  offers them.
- A prompt being typed is kept before a run starts, so Ctrl+Enter sends what is on screen.

Not proven here, for the owner to try on Windows: a real run on Ollama or SGLang with Qwen, and
on DeepSeek after the owner's yes.

### Stage 4: Tools layer and MCP server

Goal: an agent outside the studio, such as Claude Code, builds a small graph on the open canvas
through MCP, and the owner sees it happen and can undo it.

- [x] Tools layer in dihuang_core: list node types, read the graph, add and remove nodes, link
      and unlink, set a setting, move nodes, check the graph before a run. Each tool has a name,
      a plain description and a JSON schema, and calls the same graph commands as the canvas.
- [x] One tool call is one undo step, made with an MCP author, so the change log and undo know
      who made it. A bad call changes nothing and says why in one sentence.
- [x] Agents never see keys: connection tools give names and ids only; settings go through the
      settings store, so an agent can make a safety setting stricter but only propose a looser one.
- [x] MCP server in the studio: off by default (a setting), listens only on this PC, needs a
      token the studio shows; the MCP package is checked (licence, spec, a real client) before
      it is used, with a fallback ready.
- [x] The canvas shows changes from MCP as they happen, and the owner can undo them; a run
      started through MCP still asks the owner in the studio first.

Proof:

- Package: `mcp_dart` 2.4.5 (MIT, LICENSE file read; Streamable HTTP, protocol 2026-07-28 and
  older). Fallback: `dart_mcp` 0.5.2 (BSD-3, from the Dart team). Checked with two clients:
  `mcp_dart`'s own, in the tests, and the official MCP TypeScript SDK 1.32.2, by hand against a
  headless copy of the server: it listed the tools, built a Prompt into Output graph in one
  `edit_graph` call (one undo step named after it), read it back with `get_graph`, and a wrong
  token was refused.
- Core: `CanvasTools` in `tools.dart` with 14 tools: `list_node_types`, `list_connections`,
  `get_graph`, `check_graph`, `add_node`, `add_link`, `set_setting`, `set_title`,
  `move_nodes`, `remove`, `edit_graph` (several edits as one undo step; a node made earlier in
  the batch is named `@1`, `@2`, ...), `run_graph`, `get_settings`, `change_setting`. Four MCP
  settings (`mcp.enabled`, `mcp.access`, `mcp.requests_per_minute`, `mcp.port`). 23 new
  tests (212 core tests in all): the starter graph built from empty in one call and undone in
  one step; `@k` counts from the next free id and is never swapped into setting text; a bad
  batch changes nothing, sends no event and takes no ids; bad arguments of 11 kinds say why;
  no key, key name or address in `list_connections`; `check_graph` names a missing key
  variable; a looser safety value becomes a proposal and no tool approves; read-only refuses
  edits; the per-minute cap.
- Studio: `StudioMcpServer` on 127.0.0.1 with the token checked in constant time and other
  Host names refused. 11 server tests with a real client over HTTP (it builds the starter
  graph, refused edits come back as errors, a wrong or missing token and a strange Host are
  turned away, nothing outside this PC can connect, a new token locks out the old one,
  read-only hides the edit tools, the cap holds over MCP, Stop closes the port). 5 studio
  tests: MCP is off and makes no token until the owner turns it on; an agent's edit shows on
  the canvas at once, marks the file changed, shows "MCP · 1" and is undone by the owner; the
  token is kept between starts and New token replaces it; an agent turning MCP on only makes
  a proposal; a run an agent asks for opens "Run this graph?", a no sends nothing and a yes
  runs and gives back each Output node's text. 54 studio tests in all.
- Checked that the checks work: with placeholders counted wrong, with read-only skipped and
  with a key name added to `list_connections`, the core tests failed; with the server on
  0.0.0.0 the "this PC only" test failed; with the token not checked, the token tests failed.
- Looked at pictures of the top bar with MCP on, the Connect an agent dialog and the run
  question (made narrower after the first picture).

Plan changes from 4:

- The token is kept in the studio's own folder (`mcp_token.txt`), so Claude Code is set up
  once; New token replaces it. A per-start token would have meant setting it up every time.
- An agent's run waits for the owner, then gives back the outcome and each Output node's text.
- MCP has a top bar button when on, with the address, the Claude Code command (Copy) and who
  is connected.
- Moved to stage 5, where a model first calls tools inside a run: tool calls in a reply and
  the data label check on text that tools bring in.

Not proven here, for the owner to try on Windows: Claude Code itself connecting with the
command from the dialog (`claude mcp add ...`) and building on the open canvas.

### Stage 5: Builder agent node

Goal: a Builder node, given a request in plain words and a connection, builds or changes the
graph with the same tools as MCP, and the owner looks at the plan before anything changes.

- [x] Tool calls in the chat core: tool definitions are sent in the OpenAI-style `tools` field
      and `tool_calls` in a streamed reply are read, checked against each engine's real format
      (DeepSeek, Ollama, SGLang) from their docs or recorded streams, not guessed.
- [x] A Builder node (request in, connection in, report out) runs a tool loop: the model calls
      the canvas tools as `Author.builder(<node id>)`, with a cap on rounds; it reads the graph
      freely but its edits are gathered as a plan.
- [x] The plan shows on the canvas before it is applied (a list of what it adds, links, changes
      and removes); Apply makes it one undo step, Discard drops it. "Builder applies its plan"
      can be loosened to apply within the caps, only by the owner.
- [x] Caps from Settings hold: agent nodes and nodes of any kind per build, agent nodes per
      graph; builders that make builders are off; a builder may not start runs unless the owner
      turns that on. Going over a cap stops the build and says which cap.
- [ ] Moved to stage 8: text that tools bring into a run is checked against the connection's
      data label. There is nothing to check yet (see plan changes).
- [x] Tested with a fake chat server that plays scripted tool calls (including bad ones and an
      endless loop), so nothing paid is called; the owner can try it on Qwen locally.

Proof:

- Formats: SGLang and Ollama checked against streams recorded from the owner's engines (not
  committed): SGLang sends the id and name first, then the arguments in pieces; Ollama sends a
  whole call in one chunk; a call cut by the token limit ends with finish reason `length` and
  half its JSON. DeepSeek from its docs (thinking mode and tool calls pages): tools in the
  OpenAI form, results as `role: tool` with `tool_call_id`, and in thinking mode with tools
  the earlier `reasoning_content` must be sent back or the API answers 400. So a connection
  has `send_thinking_back` (on in the DeepSeek preset only), used only when tools are sent.
  DeepSeek's streamed tool calls are not documented; they are read the same OpenAI way, and
  a real call waits for the owner's yes (it costs money).
- Core: `builder.dart` with the Builder node type, `runBuild`, `applyBuildPlan`,
  `describePlan` and seven settings: `builder.rounds` (20), `builder.agent_nodes_per_build`
  (10), `builder.nodes_per_build` (40), `builder.agent_nodes_per_graph` (50),
  `builder.make_builders` (off), `builder.apply` (`after_owner_ok`), `builder.may_run` (off),
  all safety. The builder edits a copy of the graph; the plan is the commands it made there
  plus plain lines; Apply replays them on the graph as one undo step by the builder, and is
  refused if the graph changed since the build started. 8 chat tool-call tests and 18 builder
  tests (238 core tests in all), among them: a build leaves the graph untouched, its plan
  applies to a graph that can run, and one undo takes it back; a cut, broken or unknown tool
  call comes back to the model as an error and the build goes on; a model that never stops is
  stopped by the round cap with its plan so far; each cap stops the build, names its setting
  and drops only the edit that broke it; builders can't add Builders until the owner allows
  it; `run_graph` is offered only with `builder.may_run` on; a hosted connection asks first
  and a no sends nothing; Stop; and one build over real HTTP where the tool call streams in
  pieces and the thinking and tool result go back in the next request.
- Checked that the checks work: with edits going to the real graph, with the cap edit kept,
  with no changed-graph check, with builders allowed to add Builders, with `run_graph` always
  offered and with the cost and data question skipped, the builder tests failed.
- Studio: a Build button shows when the graph has a Builder (with more than one, the selected
  one is used); the Builder shows its progress and report in its body; a bar under the top
  bar lists the plan with Apply and Discard. 5 studio tests (59 in all): Apply adds the nodes
  as one undo step and picks them; Discard changes nothing; a plan made before an edit is not
  applied; with two Builders, Build waits for one to be selected; a Builder with no request
  says so and sends nothing. Looked at a picture of the plan bar and the Builder node.

Plan changes from 5:

- A build is not part of Run: the Builder has its own Build button, because it changes the
  graph rather than producing text, and a run should not change what it is running.
- Builders get the graph tools but not the settings tools: a settings change would take
  effect at once, outside the plan the owner reviews.
- "Builders that create builders" is on or off for now; a depth limit comes with stage 6,
  when a graph can hold other graphs.
- With `builder.may_run` on, a run the builder asks for runs the graph as it is now, without
  the plan, and still asks the owner first.
- The data label check moves to stage 8: no content carries a data label yet, and a
  builder's tool results are the owner's own graph, which the existing "sends text off this
  PC" question already covers. It is needed once file, web or YuemingSGLang tools bring
  labelled data into a run.

Not proven here, for the owner to try on Windows: a build with a local Qwen model, and one
with DeepSeek (which costs money, so only when the owner chooses).

### Stage 6: Canvas inside a canvas

Goal: a graph can hold another graph as one node, so a big build stays readable and a
builder can make a part of a graph that the owner opens on its own.

- [x] A Subgraph node holds a whole graph; its inputs and outputs come from Input and Output
      nodes inside it, and it saves inside the parent file.
- [x] Opening it shows the inner graph on the canvas with a path back to the parent; undo
      works inside and out.
- [x] A run goes through a Subgraph node as if its inner nodes were in place.
- [x] "Sub-graph depth" (8 levels) from Settings holds; a graph can't hold itself.
- [x] The tools (MCP and builders) can make and edit subgraphs; builders that make builders
      get a depth limit.
- [x] Copy how ComfyUI and similar tools do group nodes, with no GPL code. Checked against
      their docs and tested by widget tests; trying it by hand is left for the owner on Windows.

Proof:

- How others do it (ComfyUI's subgraph docs, Blender node groups): select nodes and convert;
  links that cross the edge become the new node's inputs and outputs; it acts like any node;
  double-click (or an edit button) opens it; a bar shows the levels and Esc goes back out;
  sockets can be renamed; nesting is allowed; unpack puts the nodes back; every copy is
  independent. All of these are here, in our own code and look. Renaming a socket is the
  Name setting on the Graph input or output node inside.
- Core: `subgraph.dart` with the Subgraph, Graph input and Graph output node types (a Subgraph
  node's sockets are worked out from the nodes inside it), `SetSubgraph` (op `set_subgraph`:
  swaps the inside and drops, in the same undo step, any outside link whose socket went away
  or no longer fits), `collapseToSubgraph`, `unpackSubgraph`, `flattenGraph` for runs and
  `SubgraphEditor`, which edits a level inside as if it were a graph of its own while every
  change is one `set_subgraph` step on the whole file, so undo and redo are shared. The inside
  is stored on the node in the graph file's own form, so a file saves and opens with no new
  format version. A setting `graph.subgraph_depth` (8, from 1 to 32, ordinary).
- A graph can't hold itself: a Subgraph holds a copy of its inside, never a reference, so
  there is nothing to point back with. Copy and paste of a Subgraph copies its inside too
  (found and fixed in this stage: paste had dropped it).
- 21 subgraph tests (265 core tests in all), among them: sockets come from the nodes inside
  with their names and types; a file with a Subgraph saves and opens; changing the inside
  drops links that no longer fit and undo puts them back; make and unpack each are one step
  and unpack gives back the same nodes and links; a run through a Subgraph gives the same
  answer as without it; nested Subgraphs run and an Output inside one shows its text; the
  depth setting stops a run and names the setting; an unlinked Subgraph input is named in
  the problem; editing two levels down drops links at every level and the file still opens;
  undo that removes the Subgraph you are in closes that view.
- Tools: `make_subgraph` and `unpack_subgraph` (16 tools now), and a `path` argument
  ("n5" or "n5/n2") on every tool that works on one level, so an MCP agent or a builder
  edits inside a Subgraph; `get_graph` lists each Subgraph's sockets and size. 3 tool tests.
- Builders: the caps count nodes inside Subgraphs (so hiding agents in one does not get round
  them), and `graph.subgraph_depth` is a cap for builders too. 3 builder tests.
- Checked that the checks work: with no link pruning, no socket nodes in runs, undo kept
  inside the level, caps that ignore the inside, tools that ignore `path`, no depth limit and
  paste dropping the inside, the tests failed.
- Studio: Ctrl+Shift+G or "Make a subgraph" in the node menu; double-click or "Open" opens
  it; a path bar ("Main graph › Subgraph n5") goes back, as does Esc with nothing picked;
  "Unpack" in the menu. A run shows each level's part: the Subgraph node shows how far its
  inside got. A problem inside a Subgraph opens it when you click it. 6 studio tests (65 in
  all), and looked at pictures of the main graph after a run and of the inside.

Plan changes from 6:

- Builder caps now count growth by node type across all levels, and new ids on the level
  the builder works on, whichever is more. Moving nodes into a Subgraph adds none; unpacking
  gives them new ids, so it counts as making them.
- The depth limit for builders that make builders is `graph.subgraph_depth`, counted from
  the main graph; `builder.make_builders` stays on or off.
- `check_graph` and `run_graph` always work on the whole file and refuse a `path`.
- Graph input and output nodes are offered on the main graph too; a run there says they only
  work inside a Subgraph. Hiding them there can come later if it confuses.

Not proven here, for the owner to try on Windows: making, opening and unpacking by hand, and
a run with a Subgraph on a local model.

### Stage 7: Dashboard

Goal: one compact panel shows the owner how many agents the file has, what each is doing and
what it cost, and who made what, so a big build made by agents stays easy to follow.

- [x] A Dashboard panel in the studio, beside the canvas, that can be hidden: counts of Agent
      and Builder nodes in the whole file, inside Subgraphs too, and by level.
- [x] Live progress while a run or build goes: waiting, running, done, failed and skipped,
      with output tokens per agent and in all, and how long each took; no polling.
- [x] Who made what: recent changes with their author (owner, an MCP agent by name, or a
      Builder by node), from the edit events, with a cap from Settings on how many are kept.
- [x] A click on a row picks that node, opening its Subgraph when it is inside one.
- [x] The same summary as a read-only MCP tool, so an outside agent can check progress
      without reading the whole graph.
- [x] Tested with widget tests and pictures, at the studio's smallest size too.

Proof:

- Core: `dashboard.dart` with `DashboardTracker` (fed by the edit events and by each node's
  run state, so nothing polls) and `DashboardSummary`: every Agent and Builder node in the file
  with its id in the whole file ("n5/n2"), level, state, output tokens and time taken; the
  count of nodes in each state; tokens in all; and recent changes, newest first, each with
  who made it, what, when, the Subgraph it was made in and the nodes it touched. The file is
  walked again only when the editor's sequence changes, not on every streamed piece.
- An edit event now says where a change was made: `path` (the Subgraph ids from the top) and
  `inside` (the ids touched there), kept with the undo step so undo and redo say it too.
  Before, a change inside a Subgraph only named the Subgraph node.
- A done Agent's run state carries its output tokens; a Builder's carries the build's.
- Two settings: `dashboard.changes_kept` (50, from 5 to 1,000) and `dashboard.show` (off: the
  Dashboard button under the canvas shows it), both ordinary.
- Tool `get_dashboard` (17 tools now): read only, so it works with MCP access set to read
  only; `changes` says how many recent changes to return (20 by default). Builders don't get
  it; they work on a copy of the graph.
- 17 core tests (dashboard_test, 282 core tests in all): counts by level with nested
  Subgraphs; node titles; the walk is redone only on a new version; states, tokens and times
  from a fake clock, and a new run starting the clock again; a real run through a Subgraph
  feeding it; changes by the owner, an MCP agent and a Builder inside a Subgraph, then an
  undo; links left out of a change's nodes; the cap and lowering it; the tool listed only
  when the app gives a dashboard, as read only, reachable with read-only access, with its
  `changes` limit and bad arguments.
- Canvas package: `DashboardPanel`, a widget of its own so YuemingSGLang can use it too.
  3 widget tests (an empty file; progress, tokens and times with thousands separators; changes
  with who, what, when and where, and a change that touched no node can't be clicked).
- Studio: 6 tests (71 in all): the button shows it and Hide hides it, kept as a setting;
  counts inside Subgraphs, and a click opens the Subgraph and picks the agent, then one at the
  top goes back out; a run seen mid-way (running) and after (done, 1,234 tokens, time) and the
  same read through `get_dashboard`; an MCP agent's change inside a Subgraph and a Builder's
  applied plan named by author, and a click on a change opens the Subgraph and picks its node;
  the changes cap and another file forgetting the changes; the smallest window, 960 by 600,
  with both side panels, a run and 14 changes, with no overflow and the list scrolling.
- Looked at pictures at 1280 by 800 and at 960 by 600. At 960 the "Dashboard" and "Hide nodes"
  buttons under the canvas covered the zoom buttons, so the Dashboard button now shows only
  while the Dashboard is hidden (it has its own Hide); a test checks they don't overlap.
- The Windows app keeps its window at least 960 by 600 (scaled for the screen), so the
  studio is never smaller than the size tested. Checked by the Windows build in CI; trying it
  by hand is for the owner.
- Found and fixed: closing a `SubgraphEditor` awaited the cancel of its listener, whose future
  comes from the root zone, so under a widget test's fake clock it never finished and an MCP
  edit with a `path` hung. It no longer waits for the cancel.
- Checked that the checks work: with no `path` on events, no time taken, the tool not read
  only, the studio not feeding run states or edits to the Dashboard, the Builder's tokens
  left out and changes kept across files, the tests failed.

Plan changes from 7:

- The Dashboard starts hidden. Shown by default it took 260 pixels from the canvas and covered
  the right of the starter graph; one click shows it, and the choice is kept.
- "Dashboard history" over days (7 days or 1,000 runs) moves to stage 9, where runs go on
  for long and several at once; for now the Dashboard shows the current or last run and the
  recent changes of the open file, in memory.
- A running agent shows "running" with no clock ticking: a live timer would redraw every
  second for nothing; the time shows once it stops.

Not proven here, for the owner to try on Windows: the Dashboard during a real run and build on
a local model, and the smallest window size.

### Stage 8: Plug into YuemingSGLang

Goal: YuemingSGLang can use the canvas as one of its pages, with its own engines, without
copying code, and the studio keeps working on its own.

Done in two parts: 8a (PR 17) the widget, host nodes, data labels, the example host and CI;
8b the tag, the guide and a Windows installer for the studio (asked for by the owner).

- [x] The canvas, Dashboard and tools can be put in another Flutter app as one widget that the
      host gives its connections, settings, storage and chat call; nothing in it assumes the
      studio. A small example host in this repository proves it. (8a)
- [x] YuemingSGLang's Dart and Flutter versions are supported (its app asks for Dart ^3.13.7);
      CI builds the packages with the lowest version they claim. (8a)
- [x] A host can add its own node types (such as YuemingSGLang's tools) and its own engine
      call, and a run uses them; tested with a fake host. (8a)
- [x] Text that tools bring into a run is checked against the connection's data label (moved
      from stage 5): text marked private never goes to a hosted connection without the
      owner's yes. (8a)
- [x] The package is pinned by a git tag, with a written guide for adding it to YuemingSGLang
      as a new page beside its chat page (its branch has no create page to replace). Any change in YuemingSGLang
      itself is made only on a branch there and only with the owner's yes. (8b)
- [x] Tested with widget tests and the example host on Windows in CI. (8a)
- [x] A Windows installer for the studio, built by CI, for the owner to install and try. (8b)

Proof (8a):

- Core: `HostNode` (a node type plus the code that runs it), `runGraph(hostNodes:)`, and the
  data label check `gateLabels`. 17 tests: a host node runs and its text goes on; without its
  code it can't run; it fails, throws or is stopped in plain words; it runs inside a Subgraph;
  it gets the text linked in and its label. Labels: unlabelled tool text counts as private,
  so a hosted connection (public by default) gets nothing and the node says how to allow it;
  a local connection takes it; text the host marks public goes; raising the connection's
  label to private lets private text go, but not secret; redact sends `[redacted: private]`
  in its place and the instructions as they are; a tool can't make text less private than
  what went into it; the new setting decides how unlabelled text counts, and an agent can only
  make it stricter.
- Canvas package: `DihuangHost` (settings, connections, the owner's questions, the engine
  call, the host's nodes), `WorkspaceController` (the graph, view, subgraphs, runs, builds,
  Dashboard and the canvas tools for agents) and `DihuangWorkspace`, made of Flutter's
  widgets only. 12 tests with a fake host: in an app with no Material at all, and in an app
  built with Flutter's own material library beside a chat page (as YuemingSGLang is); the
  host's node is offered and runs; a hosted connection is asked about and gets no private
  text; the owner's no sends nothing; an agent's run asks the host, or is refused when the
  host gives no way to ask; the canvas tools edit the graph and the Dashboard names the agent;
  Nodes and Dashboard show and hide; a host settings or connections change reaches the
  canvas; another graph clears the old run; a host node type can't take a used id.
- Studio: moved onto the same controller and widget, with its own top bar, files, recovery
  copy, MCP and pages around it. All 71 studio tests pass unchanged but for the new key names.
- Example host (`apps/example_host`): a chat page and a Canvas page, its own echo engine call
  (no engine needed), a Clock node (public) and a My note node (private). 3 tests: a run
  through its engine and nodes; the private note goes to the local engine but not to a hosted
  one, after the host's own dialog asks; an agent's run asks through the host's dialog. CI
  builds it for Windows.
- CI has a job on Flutter 3.47.0 (Dart 3.13.0, the lowest the packages claim, older than
  YuemingSGLang's 3.13.7) that analyzes and tests both packages and the example host.
- Looked at pictures of the example host and of the studio at 960 by 600 after a run.
- Checked that the checks work: with the host's nodes not passed to a run, an agent's run not
  asking, connections changes not reaching the canvas, block not blocking, a tool lowering the
  label, the prompt's label ignored and Stop ignored after a host node, tests failed.

Proof (8b):

- Installer: `apps/dihuang_studio/installer/studio.iss` (Inno Setup 6) and the Release workflow.
  On PR 18 the workflow built the studio on Windows, made
  `YueMingDiHuang-Studio-0.8.0-setup.exe` (about 11 MB), installed it silently for the current
  user with no administrator, found the app, its presets and the Start menu shortcut, opened the
  studio and found it still running after 20 seconds with its window titled
  "YueMingDiHuang Studio", closed it, uninstalled it and found the folder gone. The installer is
  kept as a download on each run; a `v*` tag also makes a draft release with it.
- Not proven: clicking through the installer by hand on a real PC, and how SmartScreen treats
  it. It is not signed, so Windows warns before it runs.
- Guide: `docs/guides/yuemingsglang.md` (the git dependency pinned to a tag, `DihuangHost` from
  YuemingSGLang's settings, connections and engine call, its tools as `HostNode`s with their
  own approvals and labels, and the canvas as a new editor tab beside the chat page). Every
  step is one the example host does and tests. Nothing was changed in YuemingSGLang.
- Tag: `v0.8.0`, made by the owner on GitHub's "Draft a new release" page, since pushing tags from here
  is refused. The Release workflow, started by hand on that tag, then adds the installer to
  that release.

Plan changes from 8a:

- The canvas widget uses Flutter's widgets only. From Flutter 3.47, `package:flutter/material`
  and `package:material_ui` are two copies of Material, and widgets from one don't see the
  other's theme; YuemingSGLang uses the first and the studio the second. So the host shows its
  own dialogs: `DihuangHost.approve` and `askAgentRun` are its questions.
- The canvas keeps nothing on disk. "Storage" is the host's: it reads and writes
  `WorkspaceController.doc`, and the settings and connections it gives.
- Data labels follow YuemingSGLang's gate: above a connection's label, a message is blocked or
  replaced by `[redacted: <label>]`. The owner's yes is raising the connection's data label
  on the Connections page, not a question during the run, so an agent can't get it by asking
  at the right time.
- Text from a host node that says no label counts as private (a new safety setting,
  `runs.unlabelled_label`), and is never less private than what went into the node.
- The key names of the run line, build line, subgraph path and the buttons under the canvas
  now start with `dihuang-`, as they belong to the canvas, not the studio.

### Stage 9: Multi-agent runs

Its goals are written in full when stage 8 is done, using what it taught: several agents
running at once within limits, runs that go on for long with their history kept over days,
and a time limit per run.

Sub-agents in chats (owner's instruction, 26 Dec 2026). A chat has one agent for now, but its rows can
already show a helper (`HelperRun`, `helperOf` in `ActivityRows`), tested with pretend ones only:

- A helper is one folded row under the call that started it, with its name, its task and its newest
  step. Its steps are never mixed with those of the main agent, and are counted apart.
- It stays folded when it fails or asks; the row says so.

Still to build with sub-agents: starting one, keeping its steps in the chat's file (a new file
version), saying in a question which agent asks, its limits on cost and rounds, and telling the main
agent which tools its helper has.

## The chat steps (24 Dec 2026)

A chat screen beside the canvas is planned in ten steps, in the owner's private plan
"DiHuang build plan". The steps built so far:

### Chat 1: Canvas borders that can be dragged

Goal: the panels around the canvas can be sized with the mouse, as in VS Code.

- [x] The Nodes list, the Dashboard and a Builder's plan each have a border to drag. It lights up
      under the pointer, and the pointer changes to the resize arrows.
- [x] Each size has a normal value and two ends (see [settings](../settings.md)); a double-click
      on the border brings the normal size back.
- [x] The size is kept after a restart, and one drag is one line in the settings change log.
- [x] In a small window (960 by 600 and up) the canvas keeps at least 400 pixels of width; the
      panels give way without losing the size that was kept.
- [x] The Check and Release workflows start only by hand.

Proof (run on Linux with `tool/check.sh`'s steps, Flutter 3.50.3):

- `apps/dihuang_studio/test/studio_borders_test.dart`, 10 tests with a mouse on the whole studio:
  each border, both ends, a pointer dragged past an end and back, a double-click, a restart, one
  change per drag and none for a click, a window made small and big again, a long plan and a
  short one, and no border for a hidden panel.
- `packages/dihuang_core/test/settings_test.dart`: the three sizes and their limits.
- Not proven: the feel of the drag and the pointer's shape on a real Windows PC.

### Chat 2a: Connections page, kept keys and Test

Goal: everything about a model server on one page, and a key pasted once.

- [x] A list of connections with how each one is, and one page for the picked one: name, address,
      key, model, Test, privacy, what uses it, delete, and Advanced.
- [x] A pasted key is kept by the system's key store, tied to the scheme, host and port it was
      given for, read back after saving, and deleted before its connection.
- [x] A key never appears in a file, a log, a message or a request to another address.
- [x] Test reaches the server, has the key accepted, lists the models with their sizes and
      thinking levels, and reads the balance and what a local model can do. It sends no prompt.
- [x] A connection can be switched off: nothing is sent to it, not even a test.
- [x] Any service in the OpenAI style can be added by the address its guide gives.
- [x] A connections file from before opens and is written back unchanged, and is copied to
      `connections.old.json` before the first change.
- [x] Runs that Claude Code starts through MCP find the kept key.

What each engine needs beyond a connection is data in `apps/dihuang_studio/presets/engines/`, so
the packages still name no engine. The new package is `flutter_secure_storage`, in the studio only.

Proof (run on Linux with `tool/check.sh`'s steps, Flutter 3.50.3):

- `packages/dihuang_core/test/connection_report_test.dart`: Test against pretend servers that
  work, refuse the key, are stopped, never answer or have no balance; the kept key and its address;
  off; the old file.
- `apps/dihuang_studio/test/connections_test.dart`: the page itself, with a key store that works,
  fails and is slow.
- `apps/dihuang_studio/test/saved_key_run_test.dart`: real sockets on this machine. A test, the
  owner's run and an agent's run carry the key to its own address; after the address changes
  nothing is sent at all; no file or log holds the key.
- Not proven: the key store on a real Windows PC, the Windows build with the new package, and a
  test against the real DeepSeek. No paid message was sent.

### Chat 2b: Model settings sent with each message

Goal: each connection has its own model settings, and every message carries them.

- [x] DeepSeek has 5 settings, Ollama 18, SGLang 11 and another service 4, each with its range.
- [x] A value outside its range isn't saved, and one in a file edited by hand is refused before
      anything is sent.
- [x] A setting that does nothing now says so, such as randomness while DeepSeek is thinking.
- [x] A setting left empty isn't sent, so the server uses its own. The longest reply is always
      sent: the connection's own, else `runs.max_output_tokens`.
- [x] Ollama is asked at its own chat address (`/api/chat`), because its OpenAI-style address can't
      set the context size. Its replies come as one JSON object on each line.
- [x] An older connection has nothing set, so its messages carry what they carried before.

The settings, their ranges and where each goes in a request are data in
`apps/dihuang_studio/presets/engines/`. A profile can't change the model, the messages, the tools
or streaming.

Proof (run on Linux with `tool/check.sh`'s steps, Flutter 3.50.3; both packages and the example
host also on Flutter 3.47.0, the lowest they claim):

- `apps/dihuang_studio/test/engine_settings_test.dart`: both ends of every range and just past
  them, every warning, and the exact request for each kind of server, with tools too.
- `packages/dihuang_core/test/model_setting_test.dart`: streaming, tool calls, errors and a reply
  that is cut off at an address that answers in lines; saving; a wrong shape or range.
- `apps/dihuang_studio/test/connections_test.dart` and `saved_key_run_test.dart`: the settings on
  the page, after a restart, and in the request of a run on the canvas.
- Not proven: a real Ollama, SGLang or DeepSeek. The requests follow their documents.

### Chat 3: Saved chats

Goal: chats are kept on this PC, one file each, before there is a screen for them.

- [x] Each chat is one file in `chats/` in the studio's own folder: its name, connection, model,
      instructions, own model settings, switches, and its messages with who wrote each reply and
      the tokens the server counted.
- [x] A file is written next to the old one and then swapped in, so a crash can't leave half a chat.
- [x] A damaged file, or one from a newer version, is reported and left where it is; the other
      chats still open.
- [x] A chat's file never holds a key: only the connection's id is in it, and a file that holds
      what looks like a key is refused.
- [x] Deleting a chat deletes its file, and Undo brings both back.
- [x] What goes to the model is worked out from the saved chat: its instructions and its newest
      messages, so a follow-up works and a long chat loses its oldest questions first.

Proof (run on Linux with `tool/check.sh`'s steps, Flutter 3.50.3):

- `packages/dihuang_core/test/saved_chat_test.dart`: every field saved and read again, twelve
  kinds of damage, a newer version, a key in five places, and what is sent for a short, a long and
  a failed chat.
- `apps/dihuang_studio/test/chat_library_test.dart`: real files on disk. A restart, a save that
  stopped in the middle, damaged files next to good ones, delete and Undo while a save is under
  way, and a full disk.

### Chat 4: The chat screen

Goal: plain chat in three columns, beside the canvas.

- [x] Canvas and Chat are a switch in the top bar and in the View menu. The canvas stays as it is
      underneath, and a run on it goes on; no key pressed on Chat reaches it.
- [x] Left: New chat (Ctrl+N), a search over names and messages, and a box for each chat with its
      connection and when it was last used. A chat can be renamed, and deleted with Undo.
- [x] Middle: replies stream in, with headings, lists, tables and code drawn as such and the
      model's thinking folded. Enter sends, Shift+Enter makes a line, and Enter that ends a word
      being composed, as in Chinese, doesn't send.
- [x] Stop keeps what has arrived. A reply that failed says why, and Try again asks anew.
- [x] Every message sends the chat so far. Past the size in Settings, or the model's own, the
      oldest messages are left out and a line in the chat says so.
- [x] Right: the model, whether data leaves this PC, the tokens the server counted, and
      instructions, longest reply and randomness for this chat only.
- [x] A paid message asks as a paid run does. A message that holds what looks like a key isn't sent.
- [x] A reply on its way is written to disk every 5 seconds, and closing the app keeps what came.

Not here yet: Plan first and Memory (chats 8 and 9). Nothing on the screen stands in for them.

Proof (run on Linux with `tool/check.sh`'s steps, Flutter 3.50.3):

- `apps/dihuang_studio/test/chat_desk_test.dart`: sending, two chats at once, paid questions, seven
  reasons not to send, long chats, deleting while a reply comes in, and a restart in the middle of
  one; then two turns, Stop, a refused key and a server that isn't running over real sockets.
- `apps/dihuang_studio/test/chat_screen_test.dart`: the screen in the whole studio, with keys and
  mouse, also in the smallest window (960 by 600).
- `apps/dihuang_studio/test/chat_text_test.dart`: how a reply is read and drawn.
- Not proven: a real Windows PC, a Chinese input method there, and a real Ollama, SGLang or
  DeepSeek. No paid message was sent.

### Chat 4b: Rename on the box, and chats for agents

Goal: a chat is renamed where it is listed, by the person or by an agent the person lets in.

- [x] A double-click on a chat's box, its pencil or F2 renames it in place. Enter or a click
      elsewhere saves, Esc leaves the old name. A single click still opens the chat at once.
- [x] Two tools: `list_chats` gives each chat's id, title and when it was last used, never a message;
      `rename_chat` gives one a new title.
- [x] One set of rules for every rename, in the core: one line, at most 80 characters, no key, and
      an empty name goes back to the first message.
- [x] The box says which agent renamed the chat, with Undo and Keep, also after a restart. With
      several, one line above the list undoes or keeps them all. Undo goes back to the person's own
      name, however many agents renamed it since.
- [x] Chats have a switch of their own, off at first (`chat.agent_access`). MCP access set to read
      only leaves just the list. The calls count towards the same limit a minute as the canvas's.
- [x] Agents outside the app come in through MCP and those inside it call the same `ChatTools`. No
      agent inside uses them yet: a Builder gets the canvas tools only, as before.

`AgentTools` in the core now holds the checks that every set of tools shares, and `ToolGroup` puts
the canvas's and the chats' tools behind one server.

Proof (run on Linux with `tool/check.sh`'s steps, Flutter 3.50.3):

- `packages/dihuang_core/test/saved_chat_tools_test.dart`: what an agent gets and doesn't, every rule, the
  switch, the shared limit, undo, and the chat's file.
- `apps/dihuang_studio/test/studio_mcp_test.dart`: a real MCP client on a real socket is refused,
  then lists and renames once the switch is on, and the owner undoes it on the box.
- `apps/dihuang_studio/test/chat_screen_test.dart` and `chat_desk_test.dart`: renaming with mouse
  and keys, while a reply comes in, and while an agent renames the same chat.
- Not proven: a real Windows PC, and Claude Code itself.

### Chat 5: Tokens and speed

Goal: the right side of a chat shows everything the server says about its tokens, and nothing it
doesn't say.

- [x] Tokens from cache and thinking tokens, read from where each kind of server puts them. A 0 the
      server sent shows as 0; a figure it left out reads "not reported".
- [x] How full the model is, as text and a bar, only when its context size is known. The last
      thinking isn't counted, because it isn't sent back.
- [x] First word, whole reply and speed of the last reply, by the app's own clock, or by the
      server's where it gives its writing time.
- [x] The figures are kept with each reply in the chat's file. Older chats open as before.

Proof (run on Linux with `tool/check.sh`'s steps, Flutter 3.50.3):

- `packages/dihuang_core/test/reply_counts_test.dart`: replies from each kind of server over real
  sockets, with and without each figure, wrong figures, and a reply that broke off.
- `apps/dihuang_studio/test/chat_screen_test.dart`: the figures on the screen and after a restart.

### Chat 6: Cost and spending limit

Goal: no paid call can take a service past the limit its owner set.

- [x] Money is whole billionths of a US dollar and prices are texts in the presets, with the day
      and page they came from (DeepSeek's on 2026-12-24). A cost is rounded up once, at the end.
- [x] Before every paid call (a chat's, a run's, a builder's and each retry) the most it could cost
      is set aside: a token for each byte of the request and the longest reply, at the peak price. A
      call that could pass the limit isn't made, and says so.
- [x] Afterwards the real cost takes its place. A reply with no token counts, or one that was
      stopped or broke off, stays counted at its most. A request the service refused counts nothing.
- [x] All connections to DeepSeek's own address share one count, at its listed prices; any other
      address has a count of its own and needs a price and a limit first. Deleting a
      connection clears nothing. Without a price or a limit nothing paid is sent.
- [x] The record is `usage.jsonl` in the app's folder, only ever added to, one JSON object a line: a
      `hold` before a call and a `done` or `free` after it. It holds no message, no chat title and no
      key. A line cut off by a crash is marked and passed over; any other damage stops paid calls.
- [x] The file is locked from reading to writing, so two windows of the app can't both take the last
      of a limit.
- [x] The right side of a chat shows its cost, the likely bill at the price of the hour, and the limit;
      from 80% on, a line above the message box says so.
- [x] "Usage and limit" on the Connections page: the limit, the price (one's own goes before the
      listed one), and the calls by day, chat or model, with the share from cache and a CSV file.
- [x] No agent can see or change a limit or a price.

A chat still asks before every paid message, as a run does. `chat.cost_ask` can change that to the
first message of each chat, and only the owner can loosen it.

Proof (run on Linux with `tool/check.sh`'s steps, Flutter 3.50.3):

- `packages/dihuang_core/test/price_test.dart` and `spend_test.dart`: exact costs, the peak hours,
  one unit below and exactly at the limit, two windows at once, retries, replies cut off or with no
  counts, and a record that is torn, damaged, newer, full or taken away.
- `apps/dihuang_studio/test/spend_studio_test.dart`: real files on disk, then a paid chat, a run and the
  Connections page in the whole studio.
- Not proven: a real Windows PC, with its file locks, and a real DeepSeek bill. No paid message was
  sent. Chinese public holidays aren't known to the app, so the likely bill can be a little high.

### MCP 1: Servers on the Connections page

Goal: the owner adds an MCP server, sees what it offers, and nothing of it runs.

- [x] A server is kept like a connection, in `servers.json` in the app's folder: a name, an address, a
      switch, what it may do, how private what it gives is, and its tools at the last test. A key is in
      the system's key store, for that address only, and apart from the keys of connections.
- [x] Test asks for the list of tools and runs none. It tries the newest way of starting (2026-07-28)
      and takes the older one (`initialize`) when the server turns that away.
- [x] Every request goes to the server's own address. Redirects aren't followed, a server on this PC is
      reached without a proxy, one elsewhere needs https, and time and size have a limit.
- [x] A tool that the server doesn't mark as only reading counts as one that changes things, and is
      left out while access is read only, as it is at first.
- [x] Each tool is kept with a fingerprint of all the server says about it, so one that changes is
      pointed out at the next test.
- [x] No message repeats a key or what a server wrote. Names and descriptions become one short line.
- [x] Context7 is ready to pick; "Other MCP server" takes any address.

Agents use the tools through a box on the canvas; that is MCP 2.

Proof (run on Linux with `tool/check.sh`'s steps, Flutter 3.50.3):

- `apps/dihuang_studio/test/server_client_test.dart`: pretend servers over real sockets that work, refuse the
  key, send the request elsewhere, never answer, are slow all the way, send too much, stop halfway,
  answer nonsense, or list a tool twice. They are written without the package the app uses.
- `apps/dihuang_studio/test/servers_page_test.dart`: adding, testing, changing and deleting on the page, once
  with a real line to a pretend server.
- `packages/dihuang_core/test/tool_server_test.dart`: the file, addresses, keys and damaged entries.
- Not proven: a real Windows PC, and the real Context7. Nothing was sent to it.

### MCP 2: The box on the canvas

Goal: an agent uses the tools that the owner ticked, and no others, and the owner stays in charge.

- [x] An MCP server node picks a server and ticks its tools; an agent takes two of them. An agent and a
      Builder now share one tool loop (`tool_loop.dart`).
- [x] Only the owner ticks. An edit by a Builder or an MCP agent that ticks a tool, or moves a tick to
      another server, is taken back whole, inside subgraphs too.
- [x] A tick holds the tool's fingerprint. When the server's description has changed, or marks it
      differently, the run stops before the model is asked, and the box says what to read.
- [x] A tool that isn't marked as only reading asks each time and shows exactly what is sent. So does
      any tool on the internet once the agent has been sent private text. Secret text never goes out. A
      no holds for the rest of the run.
- [x] What a tool gives back is as private as its server, and is checked against the model's connection
      before each round. A pair that can't work is said before the run.
- [x] Limits on rounds, calls a minute, time and text; what looks like a key is never sent.
- [x] Each use shows on the box. Stop ends a call, and takes away a question that is open.
- [x] An MCP tool node runs one ticked tool with no model: text in, text out.
- [x] The graph's file keeps the server's id and the ticks, never an address or a key.

Proof (run on Linux with `tool/check.sh`'s steps, Flutter 3.50.3):

- `packages/dihuang_core/test/mcp_box_test.dart`: the rules above with a pretend server and model.
- `packages/yueming_dihuang/test/mcp_box_view_test.dart`: picking, ticking, changed and gone tools.
- `apps/dihuang_studio/test/server_call_test.dart`: calls over real sockets that answer, fail, hang, send too
  much, are refused, moved or stopped.
- `apps/dihuang_studio/test/mcp_box_run_test.dart`: a run through the whole studio with yes, no and Stop.
- Not proven: a real Windows PC, the real Context7, and a real model that uses tools.

### MCP 3: GitHub

Goal: an agent reads the owner's repositories, and can't change one by mistake.

- [x] GitHub is ready to pick, at `https://api.githubcopilot.com/mcp/`. GitHub's docs say that it is
      there for every GitHub user, with or without Copilot; a few tools need Copilot. The page says
      how to make a token that only reads, for the repositories picked.
- [x] While access is read only, each request carries GitHub's own read-only switch
      (`X-MCP-Readonly`), so a change is refused by the app and by GitHub, and by the token.
- [x] A preset can name such headers. They go only to the address of the preset, and none can stand in
      for the key.
- [x] GitHub lists many tools, so a box starts with six that read code, issues and pull requests.
- [x] What looks like a fine-grained token counts as a key wherever the app looks for one.

Proof: `apps/dihuang_studio/test/github_server_test.dart` with a pretend GitHub, and the page in
`servers_page_test.dart`. Not proven: the real GitHub with a real token, which is the owner's to make.

### MCP 4: Files

Goal: an agent reads the folders that the owner picks, through a program that the app starts and
always stops.

- [x] Files is ready to pick. It is the official `@modelcontextprotocol/server-filesystem`, at 2.5.0. It
      needs Node.js 24 or later, which the app looks for and names when it is missing or too old.
- [x] Download gets exactly the 13 packages in `presets/programs/files/package-lock.json`, by their
      fingerprints, with no install script. A download that breaks off leaves nothing half-made.
- [x] The servers file can only name the program. What is started comes with the app.
- [x] No shell is used, so a folder's name can't be read as a command. The program gets a short list of
      settings from the PC's environment, and no key that is in there.
- [x] A whole drive, and any folder around or inside the app's own, is refused.
- [x] It is started with its own read-only switch while access is read only. Saving is ticked for one
      box at a time and asks each time. Deleting isn't possible: the program wants to ask the owner
      itself, and this app doesn't let it.
- [x] It starts for a test or a run and ends with it, on Stop, and when the app closes. A crash is said
      and it isn't started again by itself.

Proof: `apps/dihuang_studio/test/program_test.dart` with a pretend program that works, crashes, hangs,
floods or won't start, and `files_page_test.dart`. Tried once on Linux with the real server on Node.js
24.24: it read a file in the folder, refused one outside it, by `..` and by a link, saved only with
changes allowed, and was gone afterwards. Not proven: Windows.

### MCP 5: Web

Goal: an agent opens web pages and searches the web, with no key and no paid service, and can't be
sent into the owner's home network.

- [x] Web is ready to pick. Its tools are part of the app: `open_page`, and `search_web` once the owner
      gives the address of their own SearXNG (`docs/searxng.md`).
- [x] A site's name is looked up once, and that address is checked and used. This PC, the home network
      and other places that aren't on the open internet are refused, also when a page sends on to them,
      five times at most. A secure page can't send on to an open one.
- [x] A page becomes plain text of up to 20,000 characters at a time, without scripts, hidden text or
      invisible characters, and says that it is the page's own text and no instruction.
- [x] A page is read up to 2 MB, beside the app, and stopped with its call, so one that is made to be
      hard to read can't hold the app up.
- [x] No cookies, no sign-ins and no page that sent it are passed on.
- [x] It counts as on the internet, so after private text each page and search asks first, and shows
      the whole address or words that would go out.
- [x] The test of SearXNG searches nothing. It says when JSON is off, when it is busy and when it isn't
      running, and a search says which engines didn't answer.

Left out for now: Tavily as a paid backup, as it needs an account and a key.

Proof: `apps/dihuang_studio/test/web_tools_test.dart` with pretend sites and a pretend SearXNG, and
`web_page_test.dart`. Not proven: a real page, a real SearXNG, and Windows.

### Agent 1: The record of each step

Goal: every use of a tool is on record, whatever way it ends.

- [x] `ToolStep` (`tool_step.dart`) holds the server, the tool, what was sent and came back, how private
      that is, the owner's answer, the status, the time and what the model said before the call.
- [x] A step is told before its tool is used, and the tool waits until the host has kept it. So a stop
      or a crash can't hide a change.
- [x] A tool that may change things and gives no answer is `unknown`, never `failed`: it may have been
      done. A step that a rule, a no or a stop kept back is `notRun`, with why.
- [x] What looks like a key is taken out, and what was sent and came back is cut to `tools.answer_kb`.
- [x] An agent on the canvas carries its steps in its `NodeRunState`. A Builder doesn't: its plan shows
      what it did.
- [x] The question before a tool now also writes out Unicode tag characters, variation selectors and
      blanks such as U+3164.

Proof: `packages/dihuang_core/test/tool_step_test.dart` and `mcp_box_test.dart`.

### Agent 2: The activity line and the transcript

Goal: one line says what an agent does now, and a click shows all it did.

- [x] While an agent works the line shows its newest step only. Afterwards it says how many tool calls
      there were, what failed or was kept back, and the time in tools.
- [x] A question, a change that may have been done, a stop and a last step that failed show on the line
      itself. A failure that a later step put right is counted, but isn't an alarm.
- [x] The transcript lists each step with what the model said before it. A step opens to where it went,
      what was sent and what came back, with Copy. It can show only changes or only problems.
- [x] What the line says is worked out in the core (`activity.dart`). The widgets are plain Flutter ones
      (`activity_view.dart`), so the canvas and the chats share them.
- [x] On the canvas the line stands under the run's own line, one for each agent that used tools.

Proof: `packages/dihuang_core/test/activity_test.dart` and
`packages/yueming_dihuang/test/activity_view_test.dart`.

### Agent 3: What a chat remembers of its tools

Goal: the next message can build on what the tools gave back, and nothing private leaks by it.

- [x] A reply keeps its steps, how private it is, and the tokens of its earlier rounds. A chat keeps the
      tools ticked for it.
- [x] A chat with any of these is a version 2 file. One without stays version 1, so an older app still
      opens it. An older app refuses a version 2 file, because it would lose the labels.
- [x] A tool's name or argument that is called `key` or `password` doesn't make a chat unreadable.
- [x] With tools on, earlier calls go along with their answers, always in pairs. When a chat is too long,
      the oldest replies lose their tool answers first, and then the oldest questions go.
- [x] In a long run the oldest answers of tools are left out when the model has no room for them.
- [x] Every message is sent with its label, so a private reply can't reach an online model that may not
      have it, also when the model of the chat is changed later.
- [x] `chat.keep_tool_text` off keeps only which tools ran, when and how it went.

Proof: `packages/dihuang_core/test/chat_memory_test.dart`.

### Agent 4: Tools in chats

Goal: a chat uses the tools the owner ticks, under the same rules as an agent on the canvas.

- [x] Right: Tools lists each server with its tools to tick, for this chat only. A new chat starts with
      none, and no agent can tick one. A tool that changed or is gone stops the message before it is sent.
- [x] A chat goes through the same `toolLoop` and `ToolBelt` as an agent on the canvas, so the rules,
      limits and labels are the same.
- [x] A question shows in the chat it belongs to, and that chat says "Waiting for you" in the list. Two
      chats can ask at once, and Stop ends the reply of that chat.
- [x] The question before a paid message says how many calls to the model it can lead to. Each call is
      still held against the spending limit by itself.
- [x] The chat's file has each step before its tool is used.
- [x] When the rounds run out, Continue goes on from there. After a tool that may have changed something,
      Try again isn't offered, because it could be done twice; Continue is.
- [x] A message whose chat is too private for the model is refused before it is sent.
- [x] A server that asks for more input in the middle of a call gets none: the app doesn't offer that, so
      the step fails and the model goes on (read in `mcp_dart` 2.4.5, not tried).

Left for later: tools that edit files or run commands on this PC. They need a sandbox and an undo first.

Proof: `apps/dihuang_studio/test/chat_tools_test.dart`, and the group "tools" in `chat_screen_test.dart`.

### Agent 1 to 4 together with browser step 1 (25 Dec 2026)

`main` with browser step 1 was merged into `claude/agent-activity`. What the merge had to settle:

- [x] A tool is asked about in a chat with the same words, written-out characters and delayed yes as on
      the canvas. Each question waits its own second, also right after another one. The reason and the
      tool's name stand right above the buttons, so they are in view in the smallest window.
- [x] An action on a website is on record like any other tool, and its question shows in the chat or over
      the canvas, wherever the run is. No browser exists yet, so only tests with a pretend one ran.
- [x] A reply in a chat starts out knowing that earlier tools gave text to the chat.
- [x] There is one list of characters that can't be seen (`unseen.dart`).

What two reviews and the screen test found in the branch, all fixed with a test:

- [x] The thinking about a private answer could go to an online model as public.
- [x] "New chat" could come back with tools ticked.
- [x] A tool's answer with two keys in a row made the saved chat unreadable, and the inside of a private
      key was saved.
- [x] After Continue the model could miss that a tool had already changed something.
- [x] Arguments nested thousands deep could break a reply or the list of steps.
- [x] With "ask on the first message only", a yes to one call also covered a message with many.
- [x] On the canvas the activity line showed only after the run, not during it.

Checked by `bash tool/check.sh` with Flutter 3.50.4 on Windows 11, and on a real screen with a release
build, a data folder of its own, and a pretend model, tool server and paid service on this PC. Seen at
1264 x 681 and at the smallest window, 960 x 600, unless one is named:

- A new chat has no tool ticked, also when the chat before it was empty but had ticks (large).
- The question before a tool that may change things: No sent nothing, a double-click within the first
  second did nothing, and a yes sent it exactly once. Two in a row in a chat each waited (large).
- The activity line and the list of steps matched what the pretend server had logged.
- Stop during a slow tool, in a chat (large) and on the canvas (small), ended at once and said "1 may
  have been done". The server did finish that call afterwards.
- Continue after a stop and after all 8 rounds, and a question about an earlier answer of a tool, sent
  the model the earlier calls and answers (large). The chat, its steps and its ticks were there after a
  restart.
- The questions of browser step 1 about a file from elsewhere, an outside agent's run and a paid message
  still turn their yes on after a second (small). The paid one names how many calls tools can lead to.

Not proven: a real bill; a question about a website on a real screen;
two chats that ask at once on a real screen; other scalings of the screen than 100%.

Open:

- [ ] After a switch from Chat to Canvas, Ctrl+O and Ctrl+S do nothing until the canvas is clicked. This is
      in `main` too (seen 25 Dec 2026).
- [ ] When the message before Continue is itself too long to send along, the record of what its tools did
      is left out with it.
- [ ] Before a browser exists: a password typed into an app on this PC would be kept in the chat's steps.

### Tools in chats with a real model (26 Dec 2026)

A real model and a real MCP server, both on this PC and free: `qwen3.5:4b` on Ollama 0.40.26, and the
official file server 2.5.0 that the app gets from npm. The app's code needed no change.

`apps/dihuang_studio/test/live_ollama_test.dart` runs the app's own chat code without a screen. It is
skipped unless `DIHUANG_LIVE_MODEL` is set. Windows 11, Flutter 3.50.4, Node 24.21.0:

- 16 of 16 with randomness 0 and thinking off, and 16 of 16 with the app's own starting settings.
- The request went to `/api/chat` and Ollama loaded the model with the context of 16,384.
- Reading a file, a follow-up from the earlier answer of the tool, No to a write and Yes to a write each
  worked 3 of 3 times in both runs. Stop, thinking on and off, and a chat without tools worked too.
- With the Ollama profile taken out of the test's chat call, the test failed on the address, as it should.

On a real screen, 1264 x 681, release build with a data folder of its own, each seen once: adding Ollama
and Files, the download, reading, the follow-up, a write with No and with Yes, Stop, and a message after it.

- The model once left a folder out of the path, so it asked to write outside the shared folder. The
  question showed that path. After a yes the file server refused, and no file was made.
- After one No, the same tool is turned down for the rest of the reply without a new question. The line
  then says "2 refused by you" after a single No.

Not proven: a real bill, SGLang, other models, a tool server on the internet, and long chats.

### Tool rows in chats, and a warning before sending (27 Dec 2026)

Goal: a chat shows each use of a tool as it happens, and says before sending when a tool can't work.

- [x] Each step is a row in the chat (`activity_rows.dart`): its mark, tool, what it was about and how it
      went. A failed one, or one that may have been done, opens by itself. What the model said before a
      step stays as a row. The canvas keeps one line for each agent.
- [x] With more than 8 steps the earlier ones fold, but never one that runs or waits for the owner.
- [x] A long text is cut before it is drawn and read on in parts, also in the transcript: eight failed
      answers of 32 KB of characters that can't be seen took 2.1 s to draw, and now 0.13 s.
- [x] A tool's own error is headed "What the tool said", so it can't pass for the app's words.
- [x] Under Tools a server with ticked tools says every reason why it can't be used. Sending makes the
      same check afresh. The idea is from YuemingSGLang's tool card, which tells it after the run.
- [x] A tool whose text is too private for the model stops the message first, as on the canvas. Before,
      the model was called, which can cost money.
- [x] When the model, its connection, a server or a tick changes between the check and the sending,
      nothing is sent. A yes covers only as many calls as it was asked for.

Proof: `activity_test.dart`, `activity_view_test.dart`, `chat_screen_test.dart` and
`chat_tools_test.dart`, and `bash tool/check.sh` with Flutter 3.50.4 on Windows 11.

With real models on this PC, `live_ollama_test.dart`: `qwen3.5:4b` 16 of 16. `qwen3.5:9b` 13 of 16 at
first: it read only the first line of a file, and the test took for granted that all of it was read.
With the test put right, 16 of 16.

On a real screen, release build with a data folder of its own, `qwen3.5:4b` and the file server, each
seen once. At 1264 x 681: the warning for a missing folder, and that it goes after sending; two files
read and one that isn't there; a write with No. At 960 x 600: a write with Yes, and Stop.

Not proven: a real helper in a chat; two agents on the canvas, a helper's row and more than 8 steps on
a real screen (tests only); a tool server on the internet.

## The browser steps (25 Dec 2026)

Step 0, 12 proofs, is in [the results](../findings/2026-12-25-browser-proofs.md), with its trial
code in `tool/browser_proof/trial/`.

### Browser 1: The gate, before there is a browser

Goal: the rules for what an agent may do on a website, and questions the owner can trust, are in
place before any browser is.

- [x] The rules refuse, ask or allow each action (`site.dart`, `site_gate.dart`, `run_memory.dart`
      in the core): addresses are read strictly, a signed-in site is look only or asks each time,
      card numbers and one-time codes are never typed, passwords only into an app on this PC and
      after a yes each time, and after three noes websites are off for the rest of the run.
- [x] Characters that can't be seen are written out as codes in questions.
- [x] A graph that this studio didn't save as it is, unsaved work brought back, and nodes pasted
      from elsewhere ask before their ticked tools count.
- [x] An agent can't copy a ticked box, or bring ticks back by undo or redo.
- [x] A plan made after a Builder read private text waits for the owner, and says why. A plan shows
      changes inside subgraphs too, and any long setting in full.
- [x] A node remembers which of its multi-line texts an agent wrote, and the question before an
      outside agent's run lists them and the ticked tools it can use.
- [x] No edit can nest a graph deeper than a file may be, so what is saved opens again.
- [x] The yes button that sends, runs or keeps ticks works after one second. A long text to be
      sent shows its start, its end and its length. What a page says is kept apart and marked as
      possibly false.

Left out: the browser, the program that drives it, its network filter and any settings for sites.
Nothing about websites is offered in the app yet.

Proof: in `packages/dihuang_core/test/`, `site_test.dart`, `site_gate_test.dart`,
`site_run_test.dart` (with a pretend browser), `unseen_test.dart`, `ticks_test.dart`,
`written_by_test.dart`, `subgraph_test.dart` and `builder_test.dart`;
`packages/yueming_dihuang/test/paste_ticks_test.dart`; in `apps/dihuang_studio/test/`,
`studio_ticks_test.dart`, `trusted_graphs_test.dart` and `tool_ask_dialog_test.dart`.

On a real screen (25 Dec 2026, Windows 11, a release build of `4792f56` with Flutter 3.50.4, a data
folder of its own, and a pretend model, tool server and paid service), at 1264 x 681 and at the
smallest window, 960 x 600:
- A graph file from elsewhere asks before its ticks count, and shows a hidden character as a code. A
  click on "Keep the ticks" within the first second does nothing. Once kept, the same file doesn't
  ask again. Enter and Escape leave the tools unticked.
- A ticked box copied in the studio pastes with its ticks and no question; one from elsewhere asks.
- The questions before a paid run and before a tool is used turn their yes on after a second. Cancel
  and No sent nothing. A long text shows its start, its end and its length.
- An outside agent's run lists the ticked tools and the text the agent wrote; Enter says no.

Not proven: a real browser and a real website. Not seen on a real screen: the question about a
website, which nothing opens yet, and those about unsaved work brought back and about private text
for an outside agent.

### Before later steps

Before a Browser box exists:

- [ ] An agent must not be able to move or link a ticked box to another agent (today only more
      ticks are refused).
- [ ] The network filter must check the resolved IP address, as a public name such as
      `127.0.0.1.nip.io` can lead to this PC.
- [ ] Password fields named in other languages must be caught.
- [ ] The agent's window must not take the keyboard: one trial run saw a key press that the helper
      didn't send, most likely from the keyboard (see
      [the trial notes](../../tool/browser_proof/trial/README.md)).
- [ ] Page text given to a model must lose Unicode tag characters too (not those in flags): they can
      hold orders that the owner can't see.
- [ ] `site_gate.dart`, over 500 lines, is to be split.
- [ ] The program that drives the browser must report facts truthfully, as the rules can't check
      them.

Before a real sign-in:

- [ ] A session is tied to one kind of site from its start.
- [ ] A file this studio doesn't know shows its texts' writer as unknown, as a file can leave the
      mark out.

Before "Acts freely":

- [ ] The owner decides how a yes for repeated requests works.

Also open:

- [ ] An agent's edit made while the app closes and writes its files can be lost.
- [ ] Apply on a Builder's plan works at once, so a click meant for something else can land on it.
