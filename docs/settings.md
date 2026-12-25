# Settings and limits

Rule: every limit has a stated default and can be changed, on the Settings page or through MCP,
so the owner or an agent can tune defaults after testing.

- **Ordinary:** an agent may change it directly.
- **Safety:** anything that loosens a guard. An agent may only propose a looser value; it takes
  effect when the owner confirms it in the app. An agent may make a safety setting stricter directly.

Every change is logged with who made it (the owner, a builder node, or an MCP client by name) and
when, and each setting can be reset to its shipped default. Values are proposed defaults, to be
tuned once measured. The stage that builds each feature implements its settings.

| Limit | Group | Default | Can be changed to | Stage |
|:-|:-|:-|:-|:-|
| Zoom range (`canvas.zoom_min`, `canvas.zoom_max`) | Ordinary | 10% to 300% | 5% to 100%, 100% to 500% | 1b |
| Zoom step per wheel notch (`canvas.zoom_step`) | Ordinary | 1.1 times | 1.01 to 2.5 | 1b |
| Grid spacing (`canvas.grid_spacing`) | Ordinary | 20 | 4 to 200 | 1b |
| Snap to grid (`canvas.snap_always`) | Ordinary | Off (Shift while dragging snaps) | Always snap | 1c |
| Full node drawing from zoom (`canvas.detail_zoom`) | Ordinary | 50% (plain boxes below) | 0% (always full) to 100% | 1c |
| Link snap distance (`canvas.link_snap`) | Ordinary | 20 px | 0 to 60 px | 1d |
| Minimap (`canvas.minimap`) | Ordinary | Shown | Hidden | 1e |
| Left drag on empty canvas (`canvas.drag_style`) | Ordinary | Pan, wheel zooms (Ctrl+drag selects) | Select, wheel pans, Ctrl+wheel zooms | 1b |
| Width of the Nodes list (`canvas.nodes_width`): drag its edge, double-click for the default | Ordinary | 240 | 160 to 600; the canvas keeps at least 400 | Chat 1 |
| Most height of a Builder's plan (`canvas.plan_height`): drag its lower edge, double-click for the default | Ordinary | 180 | 60 to 800; the canvas keeps at least 200 | Chat 1 |
| Undo history (`editor.undo_steps`) | Ordinary | 200 steps | 20 to 2,000 | 1a |
| Recovery copy of unsaved work (`files.autosave`, `files.autosave_seconds`) | Ordinary | On, 30 s after a change | Off, or 5 s to 10 min | 1f |
| Settings change log length (`settings.log_entries`) | Ordinary | 500 entries | 50 to 10,000 | 1f |
| Nodes per graph before a warning (`canvas.nodes_warning`) | Ordinary | 500 | 10 to 100,000 | 1c |
| Sub-graph depth (`graph.subgraph_depth`): a run, and a builder's edits, stop past it | Ordinary | 8 levels | 1 to 32 | 6 |
| Time limit per agent call, reply included (`runs.call_seconds`) | Ordinary | 5 min | 10 s to 60 min | 3a |
| Time limit per graph run | Ordinary | 30 min | 1 min to 24 h | 9 |
| Retries after a failed call (`runs.retries`): only when the server is busy or fails before any reply arrives; waits 1 s, 2 s, 4 s and so on, up to 30 s | Ordinary | 2 | 0 to 10 | 3a |
| Test connection time limit (`connections.test_seconds`) | Ordinary | 10 s | 1 to 120 s | 2a |
| Largest model list answer (`connections.answer_kb`) | Ordinary | 1,024 KB | 16 KB to 16 MB | 2a |
| Local engine on another computer (`connections.local_any_host`) | Safety | Off: a local connection only talks to this machine | On; one at a public address then counts as a service on the internet (price, spending limit, cost question, no secret text) | 2a |
| Recent changes the Dashboard lists, with who made each (`dashboard.changes_kept`) | Ordinary | 50 | 5 to 1,000 | 7 |
| Dashboard beside the canvas (`dashboard.show`) | Ordinary | Hidden (the Dashboard button shows it) | Shown | 7 |
| Width of the Dashboard (`dashboard.width`): drag its edge, double-click for the default | Ordinary | 260 | 200 to 600; the canvas keeps at least 400 | Chat 1 |
| Run history kept over days | Ordinary | 7 days or 1,000 runs | Any | 9 |
| Calls a builder may make to its model in one build (`builder.rounds`) | Safety | 20 | 1 to 200 | 5 |
| Agent and Builder nodes a builder may add in one build, inside Subgraphs too (`builder.agent_nodes_per_build`) | Safety | 10 | 1 to 100 | 5 |
| Nodes of any kind a builder may add in one build, inside Subgraphs too (`builder.nodes_per_build`) | Safety | 40 | 1 to 500 | 5 |
| Agent and Builder nodes a builder may leave in the whole file, inside Subgraphs too (`builder.agent_nodes_per_graph`) | Safety | 50 | 1 to 1,000 | 5 |
| Builders that create builders (`builder.make_builders`) | Safety | Off | On (Sub-graph depth limits how deep they go) | 5 |
| Builder applies its plan (`builder.apply`) | Safety | After the owner's OK (`after_owner_ok`) | At once within the caps (`within_caps`); undo still takes it back. A plan made after reading private text always waits for the owner | 5 |
| Builder may ask to run the graph (`builder.may_run`) | Safety | Off | On (every run still asks the owner, and cost and data rules apply) | 5 |
| Runs that may cost money: a hosted service (`runs.cost_ask`) | Safety | Ask every run | Once per connection each time the app is open (`once_per_session`); the spending limit of a service is on the Connections page | 3a |
| Runs that send text off this PC: hosted, or a local engine on another computer (`runs.data_ask`) | Safety | Ask the first time for each connection each time the app is open (`first_time`) | Ask every run (`every_run`, stricter) | 3a |
| How private to count text a host app's node brings in without saying (`runs.unlabelled_label`) | Safety | Private (`private`) | Secret (`secret`, stricter) or Public (`public`, looser); a connection only gets text up to its own data label | 8 |
| Output tokens per call (`runs.max_output_tokens`), for a connection without a longest reply of its own | Safety | 4,096 | 16 to 393,216 (DeepSeek's documented most) | 3a |
| How much of a chat goes with each message (`chat.send_tokens`): the oldest messages are left out past it, and a line in the chat says so. A model's own context size, when it is known, goes before it | Safety | About 12,000 tokens | 500 to 1,000,000 | Chat 4 |
| Paid messages in a chat (`chat.cost_ask`) | Safety | Ask every message (`every_message`) | Ask on the first message of each chat while the app is open (`first_message`); the spending limit holds either way | Chat 6 |
| Spending limit of a paid service: on the Connections page, not in Settings, and no agent can change it | Owner only | US$0.50 for DeepSeek; none for another service, which sends nothing until one is set | US$0 to US$1,000 | Chat 6 |
| MCP servers agents may be given: on the Connections page, not in Settings | Owner only | None; a new one is read only, gives private data and takes 30 calls a minute | Up to 1,000 calls a minute | MCP 1 |
| Times an agent with tools may ask its model in one run (`tools.rounds`) | Safety | 8 | 1 to 100 | MCP 2 |
| Most text one tool may give back, in KB (`tools.answer_kb`) | Safety | 32 | 1 to 1,024 | MCP 2 |
| Longest one use of a tool may take, in seconds (`tools.call_seconds`) | Ordinary | 60 | 5 to 600 | MCP 2 |
| The tools an agent may use: ticked on its MCP server box, not in Settings. A graph or pasted nodes from elsewhere ask before their ticks count | Owner only | Those that only read, up to 12; else none | Any the server's access allows | MCP 2 |
| Start on the chat screen (`chat.open_first`) | Ordinary | Off (the canvas) | On | Chat 4 |
| Right side of the chat screen (`chat.side`) | Ordinary | Shown | Hidden | Chat 4 |
| Keep what a chat's tools were sent and gave back (`chat.keep_tool_text`), in the chat's file on this PC. Off keeps only which tools ran, when and how it went, and the model can't build on them in the next message | Safety | On | Off | Agent 3 |
| Agents may list and rename chats (`chat.agent_access`), never read one. A chat without a name of its own shows its first words as its title. Agents outside the studio also need the MCP server on | Safety | Off | On | Chat 4b |
| Runs at the same time | Safety | 1 local (one GPU), 4 cloud | Any number per connection | 9 |
| MCP server (`mcp.enabled`) | Safety | Off | On | 4 |
| MCP access (`mcp.access`) | Safety | Read and edit (`read_edit`) | Read only (`read_only`, stricter) | 4 |
| MCP requests per minute (`mcp.requests_per_minute`) | Safety | 120 | 1 to 10,000 | 4 |
| MCP port on this PC (`mcp.port`) | Ordinary | 47821 | 1024 to 65535 | 4 |

Fixed by design, not settings: keys are never shown to agents or stored in graphs or connection
files; a key is sent only over https or to this machine; a hosted connection must use https;
no redirect is followed; a yes to a run is kept only while the app is open and is for one
connection at one address; the MCP server
listens only on this PC (127.0.0.1, other Host names refused) and always needs its token; the
token is kept in the studio's own folder, never in a graph, and New token replaces it; a run an
agent asks for always asks the owner in the studio first, and private text it wrote goes to an
outside agent only after a second yes, secret text never; no agent can approve its own proposed
change; a builder edits a copy of the graph, so nothing changes until its plan is applied, and
a plan is never applied to a graph that changed after it was made; builders get no settings
tools; a Subgraph holds a copy of its inside, never a reference, so a graph can't hold itself.
A chat's file never holds a key: a message with what looks like one isn't sent, and one in a reply
is left out. A chat can send the whole of itself again with each message, so a paid message asks as
a run does. An agent never gets a message of a chat, and a name it gives one says which agent did
it until you keep or undo it. A reply is only shown: its links aren't opened and its pictures aren't fetched.
