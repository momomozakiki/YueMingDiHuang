# Canvas behaviours: what other node editors do, and what we pick

Stage 1r, 15 Dec 2026. One row per core feature: how each editor does it, then our choice and why.
Behaviours and ideas only. No code, names, icons or exact look are copied, and nothing is taken
from GPL code (ComfyUI and its frontend are GPL-3; litegraph, React Flow and Rete.js are MIT).

## How each fact was checked

- **tried**: done by hand in the editor's public demo, in a browser, on 15 Dec 2026.
- **docs**: read in the editor's own documentation on 15 Dec 2026 (sources at the end).
- **not found**: looked for in the docs and not found; nothing is assumed in its place.

What could not be tried, and why: ComfyUI, Node-RED and n8n have no public demo without an
install or an account. Blender is a desktop app. In the browser used here, a drag can only start
from the centre of a page element and there is no mouse wheel, so socket drags, wheel zoom and
canvas-drawn editors (litegraph) could not be tried; those rows are **docs**. Every behaviour we
pick is proven again in our own app by a widget test in the stage that builds it.

## Comparison

| Feature | ComfyUI | React Flow (xyflow) | Node-RED | n8n | Blender | Our choice |
|:-|:-|:-|:-|:-|:-|:-|
| Pan | Left drag on empty canvas in its default "Drag Navigation" mode; "Standard" mode pans with the wheel instead; Space+drag; Hand mode (H) (docs) | Pointer drag on empty pane by default; Space+drag; design-tool mode pans with scroll and middle or right drag (docs) | Not found | Space+drag, Ctrl+drag, middle drag, two fingers (docs) | Not checked | Left drag on empty canvas, middle drag, Space+drag; touchpad two-finger scroll pans. A setting switches to the design-tool style (left drag selects, wheel pans) |
| Zoom | Wheel in Drag Navigation mode; Alt+= and Alt+-; `.` fits; zoom speed 1.1 per wheel step, a setting (docs) | Scroll or pinch; Ctrl+scroll in design-tool mode; 50% to 200% by default (docs); Zoom In, Zoom Out and Fit buttons shown in the demo (tried: seen) | Not found | + and -, 0 resets, 1 fits, Ctrl+wheel (docs) | Not checked | Wheel and pinch zoom around the pointer; Ctrl+wheel also zooms; + and - zoom, 0 back to 100%, `.` fits all or the selection; 1.1 per step and 10% to 300% as settings |
| Select | Click; Ctrl+click or Shift+click adds (docs) | Dragging a node selected it (tried); Ctrl adds to the selection (docs) | Click; Ctrl+click adds or removes; Shift+click picks connected nodes (docs) | Ctrl+A all; arrow keys move to the next node (docs) | Not checked | Click selects; Ctrl+click or Shift+click adds or removes; Ctrl+A selects all; Esc clears |
| Box select | Drag a frame in Select mode; an empty frame selects the links it crosses (docs) | Shift+drag by default, whole node inside by default, "partial" as an option (docs) | Drag on empty workspace draws a lasso; wires can't be lassoed (docs) | Not found | Not checked | Ctrl+drag or Shift+drag on empty canvas draws a box (Shift adds to the selection); a node is picked when the box touches it |
| Move | Drag; smart guides line nodes up, Shift turns them off (docs); Shift+drag moves the selection (docs) | Drag moved the node (tried); arrow keys move a selected node (docs); a node is lifted on top when selected (docs) | Not found | Not found | Drag, or G then click (docs) | Drag a node by its title or empty body; all selected nodes move together; arrow keys nudge by one grid step (Shift: ten); a moved node comes to the front |
| Link | Drag from a socket with no links starts a new link (docs) | Drag from handle to handle; click one handle then another also connects; snaps within 20 px (docs) | Not found | Not found | Drag output to input; an input takes one link (docs) | Drag from output to input or input to output; click-then-click also connects; snaps to a fitting socket within 20 px; sockets that can't take the link fade while dragging |
| Drop link on empty space | Opens a menu by default; Shift+release opens the search box; both are settings (docs) | Not built in; the "add node on edge drop" example makes a new node there (docs; dropping could not be tried, see above) | Not found | Not found | Not found | Release on empty canvas opens the add-node search, filtered to node types that fit the link; the picked node appears there, already linked; Esc cancels |
| Re-route an existing link | Not found | Edges can be dragged by an end to another handle by default (docs) | Not found | Not found | Drag a link off its input to move or detach it; Ctrl+drag from an output moves all its links; Alt swaps (docs) | Drag a link's input end to another input or off into space to detach it; Ctrl+drag from an output moves all its links |
| Delete link | Select links and press Delete or Backspace; Ctrl+Alt+click breaks a link (docs) | Select and Backspace (docs); the demo has a × button on some edges (tried: seen); Backspace on a selected edge did not delete it in that demo, which may set it not deletable (tried, unclear) | Click selects one wire (docs) | Not found | Ctrl+right-drag across links cuts them (docs) | Click a link to select it, then Delete or Backspace; a small × at the middle of a hovered link; Ctrl+right-drag across links cuts them |
| Delete node | Delete or Backspace (docs) | Backspace deleted the selected node (tried) | Cut with Ctrl+X (docs) | Delete (docs) | Not checked | Delete or Backspace; undo brings the node and its links back |
| Add-node menu and search | Double-click empty canvas opens a quick search (docs); N opens the node library (docs) | Not built in (examples only) | Not found | N opens the nodes panel, Enter inserts (docs) | Not checked | Double-click empty canvas opens search at the pointer; right-click opens a menu by category with the same search at the top; a library side panel lists every node with a short description |
| Copy and paste | Ctrl+C and Ctrl+V without links in; Ctrl+Shift+V keeps links from unselected nodes (docs) | A paid example only | Ctrl+C, Ctrl+X, Ctrl+V with its own clipboard (docs) | Ctrl+C, Ctrl+V (docs) | Not checked | Ctrl+C, Ctrl+X, Ctrl+V at the pointer; Ctrl+Shift+V keeps links coming in; Ctrl+D duplicates; the clipboard holds graph JSON so a copy can go to another graph or an MCP client |
| Undo | Ctrl+Z, Ctrl+Y; one arrange, link batch or resize is one step (docs) | A paid example only | Not found | Ctrl+Z, Ctrl+Shift+Z (docs) | Not checked | Ctrl+Z; Ctrl+Y and Ctrl+Shift+Z both redo; one gesture or one agent batch is one step (built in stage 1a) |
| Groups | Ctrl+G puts a frame around the selection; resize by a corner (docs) | Sub flows: a parent node carries its children (docs, seen in the demo) | Groups exist (docs, not read in detail) | Ctrl+G groups, Ctrl+Shift+G ungroups, collapse and expand (docs) | Frames, Ctrl+J (not found in the page read) | Ctrl+G puts a titled box around the selection; dragging the box moves what's inside; it is only a visual aid and is separate from a canvas inside a canvas (stage 6) |
| Reroute points | Newer "link reroutes": points on the link itself instead of reroute nodes (docs) | Not built in | Not found | Not found | Reroute nodes (not found in the page read) | Points stored on the link, not extra nodes: Alt+click on a link adds a point, drag moves it, Delete removes it |
| Minimap | Toggle from the toolbar, the View menu or Alt+Shift+M (docs) | MiniMap that can be dragged and zoomed (docs, seen in the demo) | Not found | Not found | Not checked | A minimap in a corner, shown by default, that can be clicked and dragged; a setting hides it |
| Snap | Off by default; Shift while dragging snaps to the grid; grid 10, from 1 to 500 (docs) | snapToGrid and snapGrid options (docs) | Not found | Not found | Not checked | Off by default; Shift while dragging snaps; an "always snap" setting; grid 20 px as already planned |
| Collapse | Alt+C (docs) | Not built in | Not found | Not found | Not checked | Alt+C or a small arrow in the title bar (built in stage 1a as a command) |

## Ideas worth keeping for later stages

- Mute or bypass a node so a run skips it (ComfyUI Ctrl+M, Ctrl+B; Blender M, docs): stage 3.
- Pin a node so it can't be moved (ComfyUI P, docs): stage 1e if cheap.
- Hand mode that can't edit, for looking at a big graph safely (ComfyUI H and V, docs): stage 1e.
- Sticky notes (n8n Shift+S, docs): after stage 1e.
- Select upstream or downstream nodes (Node-RED, docs): useful for agents; stage 4 tool.

## Sources (read 15 Dec 2026)

- ComfyUI: docs.comfy.org pages "Shortcuts", "Canvas controls" and "Lite Graph settings".
- React Flow: reactflow.dev API reference for the ReactFlow component, "The viewport", and the
  examples "Feature Overview" and "Add Node On Edge Drop" (both tried in a browser).
- Node-RED: nodered.org user guide, "Selection".
- n8n: docs.n8n.io "Keyboard shortcuts".
- Blender: Blender manual, "Editing Nodes" (versions 4.2 and the current one on blender.org).
- Rete.js: retejs.pages.dev "Basic editor" guide. It names a Ctrl accumulating selection and a
  connection plugin but does not describe the gestures, so Rete.js is left out of the table.
