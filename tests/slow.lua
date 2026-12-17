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
snowWeather_nature={getRoadStage=function()return 5 end}
package.loaded['snowWeather/settings']={values={snowLevel=1,trackSeconds=600,enabled=true,modEnabled=true}}
package.loaded['snowWeather/ground']={appliedStage=function()return 5 end}
package.loaded['snowWeather/util']={safeCall=pcall}
function setExtensionUnloadMode()end
function log(level,tag,msg) if level=='E' then error(msg) end end
local counts={}
local function check(x,y,r)
  local cells,visible={},0
  for o in pairs(world) do
    if not o.hide and o.due<=frame then
      visible=visible+1
      for k in pairs(o.cells) do cells[k]=true end
    end
  end
  local missing=0
  local why=""
  local a,b=math.floor(x/3.2),math.floor(y/3.2)
  for i=-r,r do for j=-r,r do
    if not cells[field.key(a+i,b+j)] then missing=missing+1 why=why..' '..(a+i)..','..(b+j)..' off '..i..','..j end
  end end
  assert(missing==0,'frame '..frame..' missing '..missing..' r='..r..why..' queued '..layer.status().queued)
  return visible
end
local function step()
  frame=frame+1
  layer.onPreRender(1/12,1/12)
  local s=layer.status()
  assert(s.active and not s.failed)
  if frame>4 then assert(s.coreReady==9,s.coreReady) end
end
layer.onExtensionLoaded()
local function info(msg)
  local s=layer.status()
  counts[#counts+1]=msg..' near='..s.meshes..' far='..s.distant..' queued='..s.queued..' builds='..build..' rays='..rays..' tris='..tris
end
for j=1,140 do step() end
info('standing') check(0,0,35)
for i=1,240 do
  p:set(i*2.6-1,math.sin(i*0.058)*8,0.55)
  cam:set(p.x-5,p.y,2)
  for wheel=1,2 do
    local x,y=p.x,p.y+wheel*1.6-2.4
    layer.receive(7,{1,x,y,0,0.235,3900,0,2,x-2.6,y,0,0.235,3900,0})
  end
  layer.receiveBody(7,{1,p.x,p.y,0.055,2,p.x,p.y+0.3,0.07})
  step()
  check(p.x,p.y,4)
end
info('moving')
cam:set(-198.5,-100.5,2)
for i=1,320 do step() end
info('free camera')
check(p.x,p.y,32) check(cam.x,cam.y,32)
mesh.beforeCollision()
for o in pairs(world) do assert(o.hide,'collision masking') end
step() step()
check(p.x,p.y,32)
layer.setRange(0)
for i=1,6 do frame=frame+1 layer.onPreRender(1/12,1/12) end
assert(layer.status().distant==0)
check(p.x,p.y,3)
info('near only')
layer.onExtensionUnloaded()
assert(not next(world))
return table.concat(counts,'\n')
