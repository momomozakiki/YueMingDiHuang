# 0001: Starting choices

Status: decided by the owner, 15 Dec 2026.

1. **Licence:** MIT.
2. **Left drag on empty canvas:** pans. Ctrl+drag draws a selection box. A setting can swap them.
3. **Connection:** its own node with a `connection` output socket, so one connection can feed
   several agents. Graph files hold only the connection's id; keys never enter a graph.
4. **Process:** light. CI, guard tests and [state.md](../plans/state.md); more only if it earns its place.

Also agreed earlier: our own code in Flutter and Dart; no code, name, logo or exact look taken from
ComfyUI (GPL); third-party packages must be MIT, BSD or Apache-2.0; behaviours and ideas from other
node editors may be studied and reused.
