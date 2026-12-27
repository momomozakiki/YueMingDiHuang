# YueMingDiHuang

A node canvas in Flutter for building and connecting AI agents.

帝皇 (DiHuang): an emperor with his ministers and subjects, the agents. You place agent nodes on a
canvas, give each a connection (DeepSeek in the cloud, or Ollama or SGLang on your own PC), and wire
them together. Later, agents can build agents on the canvas themselves through MCP.

## Status

Stages 1 to 8 are done: you can build a graph of nodes and links in the studio app, save it,
open it again and change every setting on the Settings page (Tools > Settings, or Ctrl+,), where a
side menu lists the sections and a search box finds any setting. File, Edit, View, Run, Tools and
Help menus at the top hold every action with its shortcut. On the Connections page you add
DeepSeek, Ollama, SGLang or any other service in the OpenAI style, paste its key once if it needs
one, press Test connection, pick a model and set how it answers (thinking, longest reply,
randomness and more); a Connection
node on the canvas picks a connection, and one click swaps it.

Chat is the second screen: press Chat at the top. Your chats are on the left, the open one is in the
middle, and its model, tokens and settings are on the right. Every message sends the chat so far,
so follow-up questions work, and each chat is kept in a file of its own on this PC. Replies stream
in, Stop keeps what has arrived, and two chats can answer at the same time. Before a paid message
the studio asks, as it does for a run.

A chat can use the tools of your MCP servers: tick them under Tools on its right side. Each use of a
tool is a row in the chat, with what it was about and how it went; a row that failed is open
already. Click a row to see what was sent and what came back, or Transcript for all of them with
filters. When a ticked tool can't work, its server says why under Tools before you send. A tool that
may change things asks in the chat each time. The steps are kept in the chat's file on this PC, so
the next message can build on them; "chat.keep_tool_text" in Settings turns that off.

A paid service has a spending limit (US$0.50 for DeepSeek until you set your own). Before a message,
a run or a build is sent, the most it could cost is set aside, and nothing is sent that could pass
the limit. The right side of a chat shows what it cost, and "Usage and limit" on the Connections page
shows every paid call by day, chat or model, with a CSV file for a spreadsheet. The count uses
the listed peak price, so the bill can be lower. A model on your own PC costs nothing.

![The chat screen](docs/images/chat/1-chat.png)

The Connections page also takes MCP servers, which give agents tools. Press Add connection, pick
Context7 (current docs for coding libraries, no key needed), GitHub, Files, Web or "Other MCP server", and press
"Test and list tools": it shows what the server offers and runs none of it.

![An MCP server on the Connections page](docs/images/mcp/1-context7.png)

To let an agent use the tools, add an **MCP server** node to the canvas, pick the server on it, tick
the tools and link it into an agent's `tools` (an agent takes two). Only you can tick tools. A tool
that isn't marked as only reading asks you each time and shows exactly what it would send, and so
does any tool on the internet once the agent has read private text. The box shows each use, and Stop
ends one in the middle. An **MCP tool** node runs one ticked tool with no AI: text in, text out.
If you open a graph that this studio didn't save as it is, or paste nodes from elsewhere, it asks
before their ticks count. In a question like this, the yes button works after one second.

![An agent with an MCP server box](docs/images/mcp/2-mcp-box.png)

**GitHub** is ready to pick too. It uses GitHub's own server with its read-only switch on, and needs
a fine-grained token: on GitHub, open Settings, Developer settings, pick only the repositories an
agent may see, and give read-only access to Contents, Issues and Pull requests. What it reads counts
as private, so it goes to a model on your own PC unless you change that.

**Files** lets an agent read the folders you pick, and nothing outside them. It runs the official MCP
file server on your PC, which needs Node.js 24 or later. Press Download once: the app gets version
2.5.0 from npm into its own folder, always the same files. It starts for a test or a run and ends
right after. It reads only, until you choose "Read and change" and tick a saving tool on a box; each
save then asks you first. It can't delete anything.

**Web** opens web pages as plain text, with no key and no paid service. It never opens this PC, your
home network or a sign-in page as you, since it has none of your browser's sign-ins. To search as
well, run SearXNG, a free search program, on your PC and give Web its address: [the
steps](docs/searxng.md). A page that is drawn by scripts gives no text.

A new graph is a Prompt and a Connection linked into an Agent, and the Agent into an Output.
Press Run (or Ctrl+Enter) and the reply streams into the Output node, with the model's thinking
shown apart. Before a run that may cost money or sends your text off this PC, the studio asks
once; Cancel sends nothing.

Agents on this PC, such as Claude Code, can build on the open canvas through MCP. Turn on
"Enabled" under Agent access (MCP) in Settings, press MCP in the top bar and copy the command it shows
(`claude mcp add --transport http dihuang http://127.0.0.1:47821/mcp --header "Authorization:
Bearer <token>"`). Each change an agent makes shows on the canvas at once as its own undo step,
and a run it asks for waits for your yes. If the run wrote private text, such as from a private
MCP server, the studio asks again before the agent gets it; secret text never goes.

The same agents can tidy up your chats once you turn on "Agent access" under Chat in Settings. They
get two tools: one lists your chats by title and date, never their messages, and one renames a
chat. The chat's box then says which agent renamed it, with Undo.

A Builder node does the same from inside a graph. Add one from the node list, link a Connection
into it, type what you want in Request ("add an agent that checks the reply") and press Build.
Its model uses the same tools on a copy of the graph; you see a list of what it would add,
link, change and remove, and nothing changes until you press Apply (one undo step). Caps on
how much one build may add are under Builder in Settings.

A graph can hold graphs. Select some nodes and press Ctrl+Shift+G (or "Make a subgraph" in the
right-click menu): they become one Subgraph node, and the links that crossed the edge become its
inputs and outputs. Double-click it to open it; the bar at the top left (or Esc) takes you back
out. Inside, Graph input and Graph output nodes are its sockets; rename one with its Name.
"Unpack" puts the nodes back. Undo works the same inside and out, a run goes through Subgraphs
as if their nodes were in place, and MCP agents and Builders can make them too. How deep they
may go is "Sub-graph depth" in Settings.

Press Dashboard under the canvas for a panel on the right: how many Agent and Builder nodes the
file has (inside Subgraphs too, by level), how far a run or build got, each agent's tokens and
time, and the recent changes with who made each (you, a Builder or an MCP agent by name). Click
an agent or a change to go to it, opening its Subgraph. MCP agents read the same with the
`get_dashboard` tool. How many changes it keeps is under Dashboard in Settings.

Another Flutter app can put the whole canvas on one of its pages: `DihuangWorkspace` shows a
`WorkspaceController` made from a `DihuangHost`, which holds the app's own settings, connections,
questions for the owner, engine call and node types (`HostNode`, such as the app's tools). The
widget uses Flutter's widgets only, so it fits a Material or any other app.
[apps/example_host](apps/example_host/lib/main.dart) is a small working example. Text a host
node brings in is private unless it says otherwise, and a connection only gets text up to its
own data label (a hosted one: public), so private text is held back or replaced by a marker.
[docs/guides/yuemingsglang.md](docs/guides/yuemingsglang.md) shows how to add it to YuemingSGLang.
See [docs/plans/state.md](docs/plans/state.md) for each stage's goal and proof.

## Layout

```
packages/dihuang_core/     graph model, pure Dart (no Flutter)
packages/yueming_dihuang/  the canvas widget for Flutter
apps/dihuang_studio/       the canvas as a Windows app
apps/example_host/         another app with the canvas on one of its pages
apps/dihuang_studio/installer/  the Windows installer script (Inno Setup)
docs/                      plans, decisions, settings, research
tool/secret_scan.sh        fails if a tracked file looks like it holds a key
```

## Install the studio on Windows

Each release on the [Releases](https://github.com/momomozakiki/YueMingDiHuang/releases) page has
`YueMingDiHuang-Studio-<version>-setup.exe` for Windows 10 and 11 (64-bit). It installs for your
Windows user only, with no administrator, and adds a Start menu shortcut. The installer is not
signed, so SmartScreen may say "Windows protected your PC": choose More info, then Run anyway.
Uninstall it from Settings > Apps; your graphs, settings and connections stay in
`%LOCALAPPDATA%\YueMingDiHuang`. The [Release workflow](.github/workflows/release.yml), started by hand, builds it,
installs it on a Windows machine, opens the studio and uninstalls it again before keeping it.

The studio has one window: opening it again brings that window to the front. If one of its own files
is damaged or can't be read, the studio says which one and, before it writes over it, keeps a copy
next to it, such as `servers.old.json`, then `servers.old-2.json`, up to 10. Anything in such
a file that may be a key is left out of the copy.

## Run from source

Needs Flutter 3.47 or newer (tested with 3.50.4). On Windows the studio also needs "C++ ATL" from
the Visual Studio Installer (Individual components), for the package that keeps the keys.

```
cd packages/dihuang_core && dart test
cd packages/yueming_dihuang && flutter test
cd apps/dihuang_studio && flutter run -d windows
cd apps/example_host && flutter run -d windows
```

To try tools in chats with a real model, start Ollama and run this in `apps/dihuang_studio` (Git Bash).
It needs Node.js 24 or later and gets the file server from npm. Without the variable it is skipped.

```
DIHUANG_LIVE_MODEL=qwen3.5:4b flutter test test/live_ollama_test.dart
```

## Keys

API keys never go in this repository, in graph files or in the connections file. Paste a key once
on the Connections page: it is kept encrypted for your Windows user, in
`%APPDATA%\com.momomozakiki\YueMingDiHuang Studio`, and is tied to the address it was given for. It
is read at the moment of a call, sent only over https or to this PC, and never shown again. If you
change the address, the page asks for the key again. Deleting a connection deletes its key.

A key in an environment variable still works: open Advanced on the connection and give the
variable's name, such as `DEEPSEEK_API_KEY`.

## Licence

MIT. See [LICENSE](LICENSE).
