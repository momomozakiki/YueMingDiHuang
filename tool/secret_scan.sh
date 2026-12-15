#!/usr/bin/env bash
# Fails when a tracked file looks like it holds an API key or private key.
# Keys belong in Windows environment variables or secure storage, never in
# this public repository (plan: ground rule 4). Run from the repository root.
set -euo pipefail

patterns=(
  'sk-[A-Za-z0-9]{20,}'                      # DeepSeek / OpenAI-style keys
  'sk-ant-[A-Za-z0-9_-]{20,}'                # Anthropic keys
  'gh[pousr]_[A-Za-z0-9]{30,}'               # GitHub tokens
  'github_pat_[A-Za-z0-9_]{30,}'             # GitHub fine-grained tokens
  'AKIA[0-9A-Z]{16}'                         # AWS access keys
  'AIza[0-9A-Za-z_-]{35}'                    # Google API keys
  'xox[baprs]-[A-Za-z0-9-]{10,}'             # Slack tokens
  '-----BEGIN [A-Z ]*PRIVATE KEY-----'       # private keys
  '[A-Z_]*API_KEY[[:space:]]*[=:][[:space:]]*["'"'"']?[A-Za-z0-9_-]{16,}'  # KEY=value
)

found=0
while IFS= read -r -d '' file; do
  [[ "$file" == "tool/secret_scan.sh" ]] && continue
  for p in "${patterns[@]}"; do
    if grep -nIE -e "$p" -- "$file" >/dev/null 2>&1; then
      # Print where, not what: the match itself may be a real key.
      grep -nIE -e "$p" -- "$file" | cut -d: -f1 | sed "s|^|$file:line |"
      found=1
    fi
  done
done < <(git ls-files -z)

if [[ $found -ne 0 ]]; then
  echo "Possible secret found. Remove it, and rotate the key if it was real." >&2
  exit 1
fi
echo "No secrets found."
