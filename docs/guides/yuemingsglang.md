# Putting the canvas into YuemingSGLang

This guide shows how a Flutter app adds the canvas as one more page. It is
written for YuemingSGLang, but any Flutter app works the same way. The
example host in `apps/example_host` does every step below and is tested on
each change, so copy from it when this page and the code differ.

Nothing here changes YuemingSGLang by itself. Make the changes on a branch
of YuemingSGLang and merge them when you are happy.

## 1. Add the package

In `apps/yueming/pubspec.yaml`:

```yaml
dependencies:
  yueming_dihuang:
    git:
      url: https://github.com/momomozakiki/YueMingDiHuang.git
      ref: v0.8.0
      path: packages/yueming_dihuang
```

`dihuang_core` comes with it from the same tag. Pin a tag, not `main`, so
the canvas only changes when you move the tag. The packages need Flutter
3.47.0 or newer, which YuemingSGLang already asks for; the Check
workflow, started by hand, tests them on 3.47.0 and on the newest stable
Flutter.

The canvas uses only Flutter's widgets library, never `flutter/material` or
`material_ui`. So it sits inside YuemingSGLang's `MaterialApp` as it is, and
the app keeps its own dialogs, colours and fonts.

## 2. Give the canvas what it needs: `DihuangHost`

```dart
import 'package:dihuang_core/dihuang_core.dart';
import 'package:yueming_dihuang/yueming_dihuang.dart';

final settings = SettingsStore(coreSettings);
final connections = ConnectionLibrary();

final host = DihuangHost(
  settings: settings,
  connections: connections,
  approve: askOwnerBeforeRun,   // your dialog, returns true for yes
  askAgentRun: askOwnerAgentRun, // null means agents may never run the graph
  chat: engineCall,             // your engine call, see step 3
  nodes: yuemingTools(),        // your tools as nodes, see step 4
);
final workspace = WorkspaceController(host);
```

The canvas keeps nothing on disk. YuemingSGLang saves these where it likes,
for example with `shared_preferences` or in its own folder:

| What | Save | Load |
| --- | --- | --- |
| Settings | `settings.stateToJson()` | `settings.loadState(json)` |
| Connections | `connections.toJson()` | `connections.loadJson(json)` |
| The graph | `graphToText(workspace.doc.editor.graph)` | `graphFromText(text, workspace.types)`, then `workspace.use(GraphDocument(...))` |

Listen to `workspace.changes` to save the graph after each edit, as the
studio does for its recovery copy.

API keys never go into any of these. A connection names an environment
variable, such as `DEEPSEEK_API_KEY`, and the key is read when a call is
made. A host that keeps keys itself sets `keyStored` on the connection,
says in `DihuangHost.keyCheck` why a key can't be used, and gives the key
to its own `chat` call (or to `streamChat` through `storedKey`), after
checking that it was given for `Connection.origin`.

## 3. Use YuemingSGLang's own engine call

`chat` has the `ChatCall` shape:

```dart
Future<ChatResult> engineCall(
  Connection c,
  ChatRequest request, {
  ChatLimits limits = const ChatLimits(),
  ReadEnvironment? readEnvironment,
  void Function(ChatPiece piece)? onPiece,
  StopSignal? stop,
}) async {
  // Send request.messages (role + content) and request.maxTokens to the
  // engine that c names (c.baseUrl, c.model). Pass each streamed piece to
  // onPiece(ChatPiece(content: ...)). Stop when stop!.stopped is true.
  // Return ChatResult.ok(content: ...) or ChatResult.failed(code, message).
}
```

Wrap YuemingSGLang's Ollama or SGLang client in this function, so a run on
the canvas uses the same engine, model settings and limits as the chat
page. Leave `chat` out to use the canvas's own call, `streamChat`, which
talks to any OpenAI-style server.

## 4. Turn its tools into nodes: `HostNode`

Each tool becomes a node type and the code that runs it:

```dart
HostNode(
  NodeType(
    typeId: 'yueming.read_file',
    title: 'Read file',
    category: 'YuemingSGLang tools',
    description: 'Reads a file in the work folder.',
    inputs: const [SocketSpec('path', 'text')],
    outputs: const [SocketSpec('text', 'text')],
  ),
  (call) async {
    // Ask the owner here if the tool needs it, the same way the chat
    // page does. A no is a failed result, not an exception.
    if (!await askToolApproval('read_file', call.inputs['path'])) {
      return HostNodeResult.failed('You said no to reading the file.');
    }
    final text = await readFile(call.inputs['path']!);
    return HostNodeResult({'text': text}, label: DataLabel.private);
  },
)
```

- `call.inputs` holds the text on each input socket, `call.settings` the
  node's settings with defaults filled in.
- Call `call.progress('Reading...')` to show a line under the node, and
  check `call.stop?.stopped` in long work.
- Each tool keeps its own approval: ask inside the run function. The
  canvas asks once before a run that costs money or sends text off the PC;
  it doesn't ask for your tools.

### Data labels

Every value on the canvas carries a label: `public`, `private` or `secret`.
A Prompt node is public. A host node's output takes the higher of its
inputs' label and the label it returns. A result with no label counts as
private (setting `runs.unlabelled_label`), so a tool that forgets to say
can't leak by mistake. Map YuemingSGLang's own labels onto these three.

Before an Agent sends text to a connection, the label is checked against
the connection's data label. Private text never goes to a public-only
connection: the run stops and says why, or, if the connection says
"redact", the private part is left out and replaced by
`[redacted: private]`.

## 5. Add the canvas as a page

YuemingSGLang opens pages as editor tabs (`apps/yueming/lib/ui/editor_types.dart`,
`appEditorRegistry`). Add one more `EditorType` beside the Agent page, so
the chat page stays as it is:

```dart
EditorInput canvasInput() => const EditorInput(
  typeId: 'dihuang.canvas',
  key: 'dihuang.canvas',
  title: 'Canvas',
  params: {},
);

EditorType(
  id: 'dihuang.canvas',
  title: 'Canvas',
  icon: Icons.hub_outlined,
  status: (input) => 'Canvas: ${workspace.dashboardSummary().agentCount} agents',
  build: (context, input) => DihuangWorkspace(
    controller: workspace,
    onManageConnections: openConnectionsPage,
  ),
),
```

Keep one `WorkspaceController` for the life of the app, not one per build,
so the graph, undo history and runs survive switching tabs. Dispose it when
the app closes.

`DihuangWorkspace` brings the Run, Stop and Build buttons, the run and
build messages, the path bar for subgraphs, the node library and the
Dashboard. Pass `runButtons: false` to put Run and Stop in your own bar
instead, and call `workspace.run()` and `workspace.stopRun()` from it.

## 6. Let outside agents use it (optional)

`workspace.tools()` gives the same canvas tools the studio's MCP server
serves (add, connect, run, read the Dashboard and so on). Serve them from
YuemingSGLang's own agent loop or its own MCP server. An agent run of the
graph always asks the owner through `askAgentRun` first. An outside agent
gets public outputs as they are. Before private ones go to it, the owner is
asked through `askAgentOutput`; without that callback, or after a no, the
agent gets `[redacted: private]`. Secret text is never given. A `RunRequest`
of your own returns a `ToolResult` whose `label` says how private its text is.

## Check it works

- The example host's tests (`apps/example_host/test`) put the canvas next
  to a `flutter/material` chat page, run a graph with a host tool and an
  agent, and check that private text is held back from a public-only
  connection.
- Open the canvas tab, add a host tool node, connect it to an Agent and an
  Output, and press Run.
