# Example host

A small app that puts the YueMingDiHuang canvas on one of its pages, the way YuemingSGLang will:
a chat page it already has, and a Canvas page with `DihuangWorkspace`. It gives the canvas its
own settings, its connection, an engine call (here an echo, so no engine is needed) and two
node types of its own: Clock (public text) and My note (private text, which a hosted
connection does not get).

```
flutter run -d windows
```
