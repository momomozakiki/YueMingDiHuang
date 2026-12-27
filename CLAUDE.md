# YueMingDiHuang: rules for agents

## Versions come from the project, never from the PC

- "The version" always means the one this project sets. Read it from the project's files:
  - Flutter (and the Dart inside it): `FLUTTER_VERSION` in `.github/workflows/check.yml`.
    `release.yml` must have the same value.
  - Packages: each app's `pubspec.lock`.
  - The app itself: `version` in `apps/dihuang_studio/pubspec.yaml`.
- Don't use the global `flutter` or `dart` on PATH to decide which version to use, and don't build
  or test with it unless it is exactly the project's version. Call the project's version by its
  full path; fvm keeps it in `~/fvm/versions/<version>/bin`.
- The `>=3.47.0` in the pubspecs is the oldest Flutter the packages accept, not the one to build with.
- If the project's version isn't on this PC, say so and ask before installing it. Don't fall back
  to the global one, and don't change the project's version to match the PC.

Why: on 24 Dec 2026 a build with the global Flutter 3.47.8, instead of the project's 3.50.3,
rewrote `pubspec.lock` with different package versions, so the app and its test results were not
the project's.

## Local models for testing

- This PC has free local models on Ollama (`127.0.0.1:11434`). Use them to test anything that needs a
  real model, before any paid one: `qwen3.5:4b` first, and `qwen3.5:9b` as a second opinion.
- Tools in chats, in Git Bash, from `apps/dihuang_studio`, with the project's Flutter on PATH:
  `DIHUANG_LIVE_MODEL=qwen3.5:4b flutter test test/live_ollama_test.dart`
- Models differ in how they use a tool. When only one of them fails, read what it sent before
  blaming the app or the model.
