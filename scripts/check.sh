#!/bin/sh
# Runs the test suite on every Lua version in .lua/, then luacheck and the
# Lua language server's diagnostics. Set up .lua/ with scripts/setup-dev.sh.
#
# Usage: scripts/check.sh [busted options...]
set -eu

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

status=0

for version in 5.2 5.3 5.4 5.5; do
  busted=".lua/$version/bin/busted"
  if [ ! -x "$busted" ]; then
    echo "== Lua $version: busted not installed, run scripts/setup-dev.sh" >&2
    status=1
    continue
  fi
  echo "== Lua $version"
  "$busted" "$@" || status=1
done

echo "== luacheck"
if [ -x .lua/5.4/bin/luacheck ]; then
  .lua/5.4/bin/luacheck . || status=1
else
  echo "luacheck not installed, run scripts/setup-dev.sh" >&2
  status=1
fi

echo "== lua-language-server"
if command -v lua-language-server >/dev/null 2>&1; then
  logs=$(mktemp -d)
  lua-language-server --check . --checklevel=Hint --logpath "$logs" || status=1
  rm -rf "$logs"
else
  echo "lua-language-server not installed (brew install lua-language-server)" >&2
  status=1
fi

exit $status
