-- Flat render model with a two-frame GPU delay. Check world-space coverage.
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
local tris=0
local layer=require("snowpackLayer")
local field=require("snowpack/field")
local mesh=require("snowpack/mesh")
local frame,world,saved,rays,build=0,{},{},0,0
local p,cam=vec3(0,0,0.55),vec3(0,-6,2)
function getCameraPosition() return cam end
function getCameraQuat() return quatFromDir(vec3(0,1,-1)) end
local function obj(kind)
  local o={children={}}
  function o:setField() end
  function o:registerObject(name) if name~='' then saved[name]=self self.name=name end end
  function o:setHidden(value) self.hide=value end
  function o:addObject(child) self.children[child]=1 child.parent=self end
  function o:delete()
    if self.name then saved[self.name]=nil end
    if self.parent then self.parent.children[self]=nil end
    world[self]=nil
    for ch in pairs(self.children) do ch:delete() end
  end
  function o:createMesh(lod)
    assert(self.decalSurface=="0")
    local part=lod[1][1]
    build=build+1
    self.cells={}
    self.due=frame+2
    world[self]=1
    for _,q in ipairs(lod[1]) do
      tris=tris+#q.faces/3
      assert(#q.verts==#q.uvs and #q.verts==#q.normals)
      for j=1,#q.faces,6 do
        local a,b,c=q.verts[q.faces[j].v+1],q.verts[q.faces[j+1].v+1],q.verts[q.faces[j+2].v+1]
        assert(a and b and c and c.z==c.z and a.z==a.z)
        if q==part and math.abs(c.x-a.x)>0.001 and math.abs(c.y-a.y)>0.001 and a.z>0 then
          self.cells[field.key(math.floor((a.x+c.x)/6.4),math.floor((a.y+c.y)/6.4))]=true
        end
      end
    end
  end
  return o
end
createObject=obj
scenetree={findObject=function(n) return saved[n] end,findClassObjects=function()return{}end,MissionGroup=obj('group')}
function castRayStatic(pt,d,len)
  rays=rays+1
  if d.z<0 and pt.z>=0 and pt.z<len then return pt.z end
  return len
end
local v={getID=function() return 7 end,getPosition=function()return p end,queueLuaCommand=function()end}
be={getPlayerVehicle=function()return v end,getObjectByID=function()return v end}
FS={fileExists=function()return true end}
snowWeather_core={}
snowWeather_nature={getRoadStage=function()return 0 end}
package.loaded['snowWeather/settings']={values={snowLevel=1,trackSeconds=600,enabled=true,modEnabled=true}}
package.loaded['snowWeather/ground']={appliedStage=function()return 5 end}
package.loaded['snowWeather/util']={safeCall=function(label,fn,...) return pcall(fn,...) end}
function setExtensionUnloadMode()end
function log(level,tag,msg) if level=='E' then error(msg) end end

local cfg=require("snowWeather/settings").values
local disk
cfg.roadMode='snow'
map={findClosestRoad=function()return 1,2,0 end,getMap=function()return {nodes={{radius=8},{radius=8}}} end}
function jsonReadFile(path) return disk end
function jsonWriteFile(path,value) assert(path=='/settings/snowpack3D.json') disk=value end
local function run(n)
  for i=1,n do frame=frame+1 layer.onPreRender(1/15,1/15) end
end
layer.onExtensionLoaded()
layer.setRange(0)
assert(layer.getSnowDepth()==15)
run(6)
assert(layer.status().coreReady==9)
local surf=require("snowpack/surface")
assert(surf.contact(.1,.2,.05))
assert(surf.contact(.1,.2,1.19,1))
assert(not surf.contact(.1,.2,2,1))
assert(layer.setSnowDepth(-3)==0)
run(1) assert(not layer.status().active)
assert(layer.setSnowDepth(112)==100)
run(5) assert(layer.status().depthCm==100)
assert(disk.depthCm==100)
layer.setDepth(28) run(1)
assert(layer.status().depthCm==28 or math.abs(layer.status().depthCm-28)<1e-5)
layer.onExtensionUnloaded()
layer.onExtensionLoaded()
assert(layer.getSnowDepth()==100)
run(7)
assert(require("snowWeather/util").safeCall("collision reload",function()
  for o in pairs(world) do assert(o.hide) end
end))
local active=0
for o in pairs(world) do if not o.hide then active=active+1 end end
assert(active>=49)
cfg.roadMode="clear"
run(8) assert(not surf.contact(.1,.2,.05))
cfg.roadMode='snow' run(8)
assert(surf.contact(.1,.2,.05))
local terrainHeight=118.25
core_terrain={getTerrain=function() return {getHeight=function() return terrainHeight end} end}
surf.prepare(5)
be.getSurfaceHeightBelow=function() return -1e6 end
assert(surf.probe(-727,95,118.4,2.4)==118.25)
assert(surf.contact(-727,95,118.25)==118.25)
assert(not surf.probe(-727,95,130,2.4))
be.getSurfaceHeightBelow=function() return 118.32 end
assert(surf.probe(-727,95,118.4,2.4)==118.32)
layer.onExtensionUnloaded()
assert(not next(world))
local drift=require('snowpack/powder')
local a,b={},{}
for i=1,81 do a[i],b[i]=0,.24 end
for j=0,8 do a[6+j*9]=2.5 end
surf.scatter(a,b,8,.4,-1.6,-1.6,.24)
assert(b[41]>.24*drift.factor(0,0)+.07)
local angles={}
for j=-65,65,4 do
  local u,v=drift.uv(12,j)
  local r,s=drift.uv(12.1,j)
  assert(u==drift.uv(12,j))
  angles[math.floor(math.atan2(s-v,r-u)*18)]=true
end
local n=0 for _ in pairs(angles)do n=n+1 end
assert(n>7)
return 'PASS depth 0/15/28/100, save/reload, stale snow stage 0, explicit clear, mask/restore, wall drift and '..n..' different UV headings'
