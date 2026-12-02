#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
support="$HOME/Library/Application Support/WeComBotManager"
runtime="$support/runtime"

node_binary=""
for candidate in "$(command -v node || true)" \
  /opt/homebrew/opt/node@24/bin/node /usr/local/opt/node@24/bin/node \
  /opt/homebrew/opt/node/bin/node /usr/local/opt/node/bin/node; do
  if [[ -x "$candidate" ]] && "$candidate" -e 'process.exit(Number(process.versions.node.split(".")[0]) < 24 ? 1 : 0)'; then
    node_binary="$candidate"
    break
  fi
done

if [[ -z "$node_binary" ]]; then
  printf '%s\n' '需要 Node.js 24 或更高版本。' >&2
  exit 1
fi
export PATH="$(dirname "$node_binary"):$PATH"
if ! command -v npm >/dev/null || ! command -v swift >/dev/null; then
  printf '%s\n' '需要 npm 和 Swift 6 工具链。' >&2
  exit 1
fi

umask 077
mkdir -p "$runtime"
if ! cmp -s "$root/Runtime/package-lock.json" "$runtime/package-lock.json" ||
   [[ ! -f "$runtime/node_modules/.package-lock.json" ]]; then
  install -m 600 "$root/Runtime/package.json" "$runtime/package.json"
  install -m 600 "$root/Runtime/package-lock.json" "$runtime/package-lock.json"
  (cd "$runtime" && npm ci --ignore-scripts --no-audit --no-fund)
fi

node_path_file="$(mktemp "$support/.node-path.XXXXXX")"
printf '%s\n' "$node_binary" > "$node_path_file"
mv "$node_path_file" "$support/node-path"
exec "$root/script/build_and_run.sh" --install
