#!/bin/sh
# Sets up the development tools in .lua/: Lua 5.2, 5.3, 5.4 and 5.5, each
# with its own LuaRocks and busted, plus luacheck (installed with Lua 5.4).
#
# Usage: scripts/setup-dev.sh [VERSION...]
#   Sets up the given Lua versions (5.2, 5.3, 5.4, 5.5), or all of them.
#
# Needs hererocks (pip install hererocks), a C compiler, curl and network
# access. Safe to run again: finished steps are skipped. The installations
# contain absolute paths: after moving the project, delete .lua/ and run this
# again.
set -eu

ROOT=$(cd "$(dirname "$0")/.." && pwd)
LUA_DIR="$ROOT/.lua"

# hererocks cannot build Lua 5.5 yet, so 5.5 is built from the release
# tarballs. Checksums: lua.org's download page; the LuaRocks one was taken
# from the downloaded release (LuaRocks publishes PGP signatures only).
LUA55_VERSION=5.5.1
LUA55_SHA256=1c4b4068d67061f2a2231ad2b5422e77acea1487ea9890f6320af614f4373dce
LUAROCKS_VERSION=3.13.0
LUAROCKS_SHA256=245bf6ec560c042cb8948e3d661189292587c5949104677f1eecddc54dbe7e37

if [ $# -eq 0 ]; then
  set -- 5.2 5.3 5.4 5.5
fi
for version in "$@"; do
  case "$version" in
    5.2 | 5.3 | 5.4 | 5.5) ;;
    *)
      echo "Unsupported Lua version: $version (use 5.2, 5.3, 5.4 or 5.5)" >&2
      exit 2
      ;;
  esac
done

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

# download URL SHA256 FILE
download() {
  curl -fsSL --retry 3 -o "$3" "$1"
  echo "$2  $3" | shasum -a 256 -c - >/dev/null || {
    echo "Checksum mismatch for $1" >&2
    exit 1
  }
}

# Lua 5.2 to 5.4 with hererocks. Without readline, which only the
# interactive prompt uses: its headers are often missing (e.g. on CI runners).
install_with_hererocks() {
  if [ ! -x "$LUA_DIR/$1/bin/luarocks" ]; then
    hererocks "$LUA_DIR/$1" --lua "$1" --luarocks latest --no-readline
  fi
}

# Lua 5.5 and LuaRocks from the release tarballs.
install_lua55() {
  prefix="$LUA_DIR/5.5"
  if [ ! -x "$prefix/bin/lua" ]; then
    download "https://www.lua.org/ftp/lua-$LUA55_VERSION.tar.gz" "$LUA55_SHA256" "$WORK/lua.tar.gz"
    tar xzf "$WORK/lua.tar.gz" -C "$WORK"
    case "$(uname -s)" in
      Darwin) target=macosx ;;
      Linux) target=linux ;;
      *) target=posix ;;
    esac
    make -C "$WORK/lua-$LUA55_VERSION" "$target"
    make -C "$WORK/lua-$LUA55_VERSION" install INSTALL_TOP="$prefix"
  fi
  if [ ! -x "$prefix/bin/luarocks" ]; then
    download "https://luarocks.github.io/luarocks/releases/luarocks-$LUAROCKS_VERSION.tar.gz" \
      "$LUAROCKS_SHA256" "$WORK/luarocks.tar.gz"
    tar xzf "$WORK/luarocks.tar.gz" -C "$WORK"
    (
      cd "$WORK/luarocks-$LUAROCKS_VERSION"
      ./configure --prefix="$prefix" --with-lua="$prefix"
      make
      make install
    )
  fi
}

# install_rock VERSION ROCK
install_rock() {
  rocks="$LUA_DIR/$1/bin/luarocks"
  "$rocks" show "$2" >/dev/null 2>&1 || "$rocks" install "$2"
}

for version in "$@"; do
  if [ "$version" = 5.5 ]; then
    install_lua55
  else
    install_with_hererocks "$version"
  fi
  install_rock "$version" busted
  if [ "$version" = 5.4 ]; then
    install_rock "$version" luacheck
  fi
done

echo "Done. Run scripts/check.sh to test and lint."
