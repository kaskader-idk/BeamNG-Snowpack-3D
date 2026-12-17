#!/bin/sh
# Führt die Tests mit der mitgelieferten Lua 5.1 aus (LuaJIT ist nicht
# nötig). Das BeamNG-mathlib lädt im Kompatibilitätsweg, sobald eine
# FFI-Attrappe auf dem Paketpfad liegt.
set -e
cd "$(dirname "$0")/.."
LUA=${LUA:-../tools/lua51/lua5.1.exe}
: "${BEAMNG_HOME:=D:/SteamLibrary/steamapps/common/BeamNG.drive}"
export BEAMNG_HOME
for test in ${*:-tests/terrain14.lua tests/displacement.lua tests/test-field.lua tests/test-body.lua tests/test-field-integration.lua tests/coverage.lua tests/controls.lua tests/options.lua tests/obstacles.lua tests/forces.lua tests/remote.lua tests/slow.lua tests/test.lua tests/lag.lua tests/clumps.lua tests/noloss.lua}; do
  printf '%-24s ' "$(basename "$test")"
  "$LUA" "$test" >/dev/null
  echo OK
done
