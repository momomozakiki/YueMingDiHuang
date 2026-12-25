# Points left for later from the review of #24 to #37

Date: 25 Dec 2026. Reviewed up to commit `e365f56`. The serious and medium findings were fixed in
#37. What follows was judged low and left open. All of it comes from reading the code; nothing here
was reproduced by running the app. "Unproven" marks what the reviewer could not confirm.

## Privacy and keys

- **Approval dialog hides some characters.** `_unseen` in `packages/dihuang_core/lib/src/mcp_box.dart`
  misses Unicode tag characters (U+E0000 to U+E007F), variation selectors (U+FE00 to U+FE0F) and
  blanks such as U+3164. Fix: escape them too, by whole code point.
  **Fixed 25 Dec 2026** (step 1 of the browser work).
- **Ticks in an opened graph file are trusted.** `open()` in `apps/dihuang_studio/lib/main.dart`: a
  graph from someone else can arrive with tools already ticked. Fix: list them and ask, or clear them.
  **Fixed 25 Dec 2026** (step 1 of the browser work).
- **A Builder can turn private text into a node setting.** With `builder.may_run` on, it could write
  run text into a setting, which `get_graph` then shows as public. Fix: when `BuildResult.label` is
  above public, don't apply by itself, and warn in the plan.
  **Fixed 25 Dec 2026** (step 1 of the browser work).
- **A copy of damaged JSON can keep a key.** `packages/dihuang_core/lib/src/file_keys.dart` misses a
  key without a known shape when its field name is followed by a comma or bracket, or has no colon.
- **Slow on odd files (unproven).** The trimming regex in `_loose`, same file, is quadratic on a very
  long run of spaces inside a key's value. Fix: trim with a loop from the end.

## Starting and closing

- **A tool program still starting may stay open (unproven).** `apps/dihuang_studio/lib/server_client.dart`
  adds a program to `_programs` only after its tools are listed. Fix: add it before connecting.
- **A start while the studio closes can leave none open.** The first window is still visible, so the
  second start hands over to it and ends. Fix: hide the window once closing is certain.
- **A minimised studio run as administrator may not come forward (unproven).**
  `apps/dihuang_studio/windows/runner/single_instance.cpp`. Fix: show a message if it stays minimised.

## Chats

- **New chat can keep the wrong model.** `ChatLibrary.create` returns a blank chat with its old
  connection, although `ChatDesk.create` says it uses the open chat's model.

## Not reviewed

- The quality of the tests, the source of the npm file server and the inside of `mcp_dart`.
- Real GitHub, DeepSeek, SearXNG and Context7 accounts.
