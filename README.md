# YueMingDiHuang

A node canvas in Flutter for building and connecting AI agents.

帝皇 (DiHuang): an emperor with his ministers and subjects, the agents. You place agent nodes on a
canvas, give each a connection (DeepSeek in the cloud, or Ollama or SGLang on your own PC), and wire
them together. Later, agents can build agents on the canvas themselves through MCP.

## Status

Stage 1 (the canvas) is done: you can build a graph of nodes and links in the studio app, save it,
open it again and change every setting on the Settings page. Connections and agents come next. See
[docs/plans/state.md](docs/plans/state.md) for each stage's goal and proof.

## Layout

```
packages/dihuang_core/     graph model, pure Dart (no Flutter)
packages/yueming_dihuang/  the canvas widget for Flutter
apps/dihuang_studio/       the canvas as a Windows app
docs/                      plans, decisions, settings, research
tool/secret_scan.sh        fails if a tracked file looks like it holds a key
```

## Run

Needs Flutter 3.47 or newer (tested with 3.50.3).

```
cd packages/dihuang_core && dart test
cd packages/yueming_dihuang && flutter test
cd apps/dihuang_studio && flutter run -d windows
```

## Keys

API keys never go in this repository. DeepSeek's key is read from the `DEEPSEEK_API_KEY`
environment variable at the moment of a call.

## Licence

MIT. See [LICENSE](LICENSE).
