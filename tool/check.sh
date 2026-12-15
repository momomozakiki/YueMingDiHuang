#!/usr/bin/env bash
# Runs the same checks as CI's "Analyze and test" job, on this machine.
# Use it before every push: bash tool/check.sh
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
bash "$root/tool/secret_scan.sh"
for dir in packages/dihuang_core packages/yueming_dihuang apps/dihuang_studio apps/example_host; do
  echo "== $dir"
  cd "$root/$dir"
  if [ "$dir" = packages/dihuang_core ]; then
    dart pub get >/dev/null
    dart format --output=none --set-exit-if-changed .
    dart analyze --fatal-infos
    dart test
  else
    flutter pub get >/dev/null
    dart format --output=none --set-exit-if-changed .
    flutter analyze --fatal-infos
    flutter test
  fi
done
echo "All checks passed."
