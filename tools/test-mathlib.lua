-- Use the same FFI vector types as the game when running under LuaJIT.
-- Plain Lua's failed pcall(require, 'ffi') returns a truthy error message.
-- Only in that case, present nil to mathlib during its initialisation.
local path=assert(os.getenv('BEAMNG_HOME'),'Set BEAMNG_HOME')..'/lua/common/mathlib.lua'
if pcall(require,'ffi') then return dofile(path) end
local loadModule=require
require=function(name)
  if name~='ffi' then return loadModule(name) end
end
local ok,err=pcall(dofile,path)
require=loadModule
if not ok then error(err,0) end
