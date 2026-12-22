#!/bin/sh
# One process per test. Use LuaJIT when available, or plain Lua 5.1.
set -eu
cd "$(dirname "$0")/.."
if [ -z "${LUA:-}" ]; then
  if command -v luajit >/dev/null 2>&1; then LUA=luajit
  elif [ -x ../tools/lua51/lua5.1.exe ]; then LUA=../tools/lua51/lua5.1.exe
  else LUA=lua5.1
  fi
fi
if [ "$#" -eq 0 ]; then
  if [ -f "${BEAMNG_HOME:-}/lua/common/mathlib.lua" ]; then
    set -- tests/*.lua
  else
    printf '%s\n' 'Without BEAMNG_HOME, running the standalone tests.'
    set -- tests/terrain14.lua tests/displacement.lua tests/test-field.lua tests/banks.lua \
      tests/contour.lua tests/trees.lua tests/lag.lua tests/noloss.lua \
      tests/edge20.lua tests/granular20.lua tests/bumper22.lua tests/front22.lua \
      tests/spin22.lua tests/wake22.lua tests/roadside.lua tests/polemesh.lua
  fi
fi
for test in "$@"; do
  printf '%-28s ' "$(basename "$test")"
  "$LUA" "$test"
  echo OK
done
