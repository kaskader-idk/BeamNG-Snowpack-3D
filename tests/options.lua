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
-- 15 FPS render loop. Snow grows only on the simulation clock and uses
-- the live intensity, not the real duration of a paused menu.
cfg.snowfall=true
cfg.intensity=.5
layer.setSnowDepth(100)
layer.setOption('rate',140)
layer.setOption('growth',true)
layer.setOption('ai',true)
assert(disk.rate==60 and disk.growth and disk.ai)
run(60)
local h=layer.status().depthCm
assert(h>101 and h<=102.01,h)
for i=1,20 do layer.onPreRender(.25,0) end
assert(layer.status().depthCm==h)
cfg.snowfall=false
run(15)
assert(layer.status().depthCm==h)
layer.setOption('growth',false)
cfg.snowfall=true
run(15)
assert(layer.status().depthCm==h)
layer.setOption('rate',0)
assert(disk.rate==1)
layer.setDepth(18)
layer.setOption('ploughed',true)
assert(disk.ploughed)
local nodes={a={pos=vec3(-12,0,0),radius=3.6,links={b={lanes='+-'}}},b={pos=vec3(12,0,0),radius=3.6,links={}}}
map.getMap=function()return {nodes=nodes} end
run(16)
local roads=require('snowpack/roads')
local centre=roads.profile(0,1.8,0)
local groove=roads.profile(0,1,0)
local berm,grime=roads.profile(0,3.8,0)
assert(centre>groove and groove>0 and berm>1 and grime>.5)
assert(roads.profile(0,1,5)==1 and roads.profile(0,9,0)==1)
local other={}
for j=1,8 do
  local commands={}
  local s={commands=commands}
  function s:getID() return 7+j end
  function s:getActive() return true end
  function s:getJBeamFilename() return 'pickup' end
  function s:getWheelCount() return 4 end
  function s:getPosition() return vec3(0,j,.5) end
  function s:queueLuaCommand(cmd) commands[#commands+1]=cmd end
  other[j]=s
end
function be:getObjectCount() return 8 end
function be:getObject(i) return other[i+1] end
function be:getObjectByID(id) return id==7 and v or other[id-7] end
run(10)
assert(layer.status().traffic==6)
assert(other[1].commands[1]:find('true,true,true',1,true) and not other[8].commands[1])
layer.receive(8,{0,0,1,0,.24,3800,0})
layer.receive(9,{0,0,4,0,.24,3800,0})
layer.receive(15,{0,1,1,0,.24,3800,0})
assert(layer.status().trafficReports==2)
assert(field.displacement(0,1,0)<0 and field.displacement(0,4,0)<0)
assert(field.displacement(0,2.4,0)==0 and field.displacement(1,1,0)==0)
layer.setOption('ai',false)
run(1)
assert(layer.status().traffic==0)
assert(other[1].commands[#other[1].commands]:find('setActive(false)',1,true))
layer.onExtensionUnloaded()
layer.onExtensionLoaded()
local o=layer.getOptions()
assert(o.depth==18 and o.ploughed and not o.ai and not o.growth and o.rate==1)
return 'PASS accumulation, pause, intensity, persistence, mapped roads/decks, AI budget, isolation, deactivation'
