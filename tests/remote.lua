-- AI tracks outside the near patch. Simulate a two-frame render delay.
-- Lua 5.1 kennt kein ffi, das BeamNG-mathlib braucht aber vec3/quat.
-- Ohne ffi nimmt es seinen reinen Lua-Weg. Lua merkt sich einen
-- Fehlversuch, deshalb liefert require('ffi') nur waehrend des Ladens nil.
local plainRequire=require
require=function(name)
  if name=='ffi' then return nil end
  return plainRequire(name)
end
dofile(assert(os.getenv("BEAMNG_HOME"),"Set BEAMNG_HOME").."/lua/common/mathlib.lua")
require=plainRequire
package.path="src/lua/ge/extensions/?.lua;"..package.path
local field=require('snowpack/field')
local mesh=require('snowpack/mesh')
local world,named,frame,builds={}, {},0,0
local function object()
  local o={children={}}
  function o:setField() end
  function o:registerObject(name)
    if name~='' then named[name],self.name=self,name end
  end
  function o:setHidden(value) self.hide=value end
  function o:addObject(child) self.children[child]=1 child.parent=self end
  function o:delete()
    if self.name then named[self.name]=nil end
    if self.parent then self.parent.children[self]=nil end
    world[self]=nil
    for ch in pairs(self.children) do ch:delete() end
  end
  function o:createMesh(lod)
    self.due=frame+2
    local v=lod[1][1].verts
    if #v==441 then builds=builds+1 end
    local marks={}
    for _,p in ipairs(v) do
      if p.z>0 and p.z<.1 then
        marks[math.floor(p.x/.16+.5)..':'..math.floor(p.y/.16+.5)]=true
      end
    end
    world[self]=marks
  end
  return o
end
createObject=object
scenetree={findObject=function(n) return named[n] end,findClassObjects=function()return{}end,MissionGroup=object()}
function castRayStatic(pt,d,len)
  if d.z<0 and pt.z>=0 and pt.z<len then return pt.z end
  return len
end
local dirty={}
local function run(n)
  for i=1,n do
    builds,frame=0,frame+1
    mesh.update(0,0,.5,dirty,.05,.05)
    assert(builds<=1,'exceeded background budget')
  end
end
local function imprint(x,y)
  field.press(x,y,0,x,y,0,.4,8000,0,dirty)
end
local function marked(x,y)
  local id=math.floor(x/.16+.5)..':'..math.floor(y/.16+.5)
  for o,marks in pairs(world) do
    if not o.hide and o.due<=frame and marks[id] then return true end
  end
  return false
end
mesh.start(.24,5,100)
run(75)
imprint(20,1.6)
imprint(-20,-1.6)
imprint(22.88,-1.6)
run(7)
assert(marked(20,1.6) and marked(-20,-1.6) and marked(22.88,-1.6),'no remote ruts')
imprint(20.8,1.6)
run(4)
assert(marked(20.8,1.6),'subsequent change delayed')
mesh.beforeCollision()
for o in pairs(world) do assert(o.hide) end
mesh.afterCollision()
assert(marked(20.8,1.6))
imprint(35,1.6)
imprint(40,1.6)
run(1)
mesh.reset(true)
assert(not next(world))
mesh.start(.24,5,100)
run(12)
assert(not marked(35,1.6) and not marked(40,1.6),'old queue survived reset')
mesh.reset(true)
assert(not next(world))
return 'PASS remote ruts outside player patch, updates, one background build per frame, collision masking and shutdown'
