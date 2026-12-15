# Connection presets

Starting points for the Connections page. Each file is one connection in the
`yueming_dihuang.connections` shape, with no key in it: a connection that needs a
key gives only the name of the environment variable that holds it
(`credential_ref`), and the key is read from there at call time.

- `deepseek.json`: DeepSeek's hosted API. Set `DEEPSEEK_API_KEY` as a Windows
  user environment variable first. The models come from Test on the
  Connections page (DeepSeek's docs list them at `GET /models`). Chat goes to
  `POST /chat/completions`, as DeepSeek's docs give it.
- `ollama.json`: Ollama on this PC, port 11434, models from `GET /api/tags`,
  chat at its OpenAI-style `POST /v1/chat/completions`.
- `sglang.json`: SGLang on this PC (for example in WSL), port 30000, models
  from `GET /v1/models`, chat at `POST /v1/chat/completions`.

`127.0.0.1` is used rather than `localhost`, because on Windows `localhost` may
resolve to `::1` first, which WSL's port forwarding and Ollama's default bind
don't both serve (found in YuemingSGLang's bench notes).
