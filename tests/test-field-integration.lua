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
local f=require("snowpack/field")
local toggle={modEnabled=true,enabled=true,snowLevel=1,trackSeconds=60}
local shelter=false
package.loaded["snowWeather/settings"]={values=toggle}
local oldCallback=function(label,fn,...) return pcall(fn,...) end
local util={safeCall=oldCallback}
package.loaded["snowWeather/util"]=util
local guardCalls=0
package.loaded["snowWeather/ground"]={appliedStage=function() return 5 end}
package.loaded["snowpack/surface"]={contact=function(x,y,z) if not shelter then return 0,1 end end}
package.loaded["snowpack/mesh"]={start=function() end,reset=function() end,stats=function() return 0,0 end,update=function(x,y,z,dirty) table.clear(dirty) end}
if not table.clear then table.clear=function(t) for k in pairs(t) do t[k]=nil end end end
package.loaded["snowpack/mesh"].beforeCollision=function() guardCalls=guardCalls+1 end
scenetree={MissionGroup={}}
snowWeather_core={}
snowWeather_nature={getRoadStage=function() return 5 end}
function setExtensionUnloadMode() end
function log(kind,tag,msg)
  assert(kind~="E",msg)
end
FS={fileExists=function() return true end}
extensions={load=function(name) assert(name=="snowpackWheels") end}
local vel=vec3(0,12,0)
local pos=vec3(0,0,1)
local nodes={
  [0]=vec3(-.2,0,-.6),[1]=vec3(.2,0,-.6),[2]=vec3(.12,0,-1),
  [3]=vec3(-.2,-2.4,-.6),[4]=vec3(.2,-2.4,-.6),[5]=vec3(-.12,-2.4,-1)
}
local front={node1=0,node2=1,lastTreadContactNode=2,dynamicRadius=.4,downForceRaw=4000,
  contactMaterialID1=1,contactMaterialID2=2,tireWidth=.24,lastSlip=.1}
local rear={node1=3,node2=4,lastTreadContactNode=5,dynamicRadius=.4,downForceRaw=4000,
  contactMaterialID1=1,contactMaterialID2=2,tireWidth=.24,lastSlip=.1}
wheels={wheels={[0]=front,[1]=rear}}
playerInfo={firstPlayerSeated=true}
particles={getMaterialsParticlesTable=function() return {{name="RUBBER"},{name="SNOW"}} end}
local commands,events,forces={},{},{}
local function drain(q)
  for i,s in ipairs(q) do assert(loadstring(s))() end
  table.clear(q)
end
obj={
  getID=function() return 123 end,
  getVelocity=function() return vel end,
  getNodeVelocityVector=function(self,id) assert(nodes[id]) return vel end,
  getNodePosition=function(self,id) return assert(nodes[id]) end,
  applyForceVectorTime=function(self,id,v,dt) forces[id]=v.y end,
  getPosition=function(self) return pos end,
  queueGameEngineLua=function(self,s) events[#events+1]=s end,
  queueLuaCommand=function(self,s) commands[#commands+1]=s end
}
be={
  getPlayerVehicle=function(self,id) assert(id==0) return obj end,
  getObjectByID=function(self,id) assert(id==123) return obj end
}
snowpackWheels=dofile("src/lua/vehicle/extensions/snowpackWheels.lua")
snowpackLayer=dofile("src/lua/ge/extensions/snowpackLayer.lua")
local w=snowpackWheels
local ge=snowpackLayer
ge.onExtensionLoaded()
local dt=1/60
local function tick(n)
  for i=1,n do
    table.clear(forces)
    drain(commands)
    w.updateGFX(dt)
    drain(events)
    ge.onPreRender(dt,dt)
    pos=pos+vel*dt
  end
end
tick(100)
local status=ge.status()
assert(util.safeCall~=oldCallback)
local ok,val=util.safeCall("collision reload",function(v) return 2*v end,7)
assert(ok and val==14 and guardCalls==1)
assert(util.safeCall("something else",function() end) and guardCalls==1)
assert(status.active and status.depthCm==15 and status.reports>45 and status.presses>90)
assert(forces[0]<0 and forces[3]<0 and forces[0]<forces[3])
local dragFront=forces[0]+forces[1]
local dragRear=forces[3]+forces[4]
local initial=f.looseness(0,6.6,0)
assert(initial<0.24)
shelter=true
tick(4)
assert(not next(forces))
shelter=false
tick(4)
assert(next(forces))
front.downForceRaw=0
rear.downForceRaw=0
tick(1)
assert(not next(forces))
tick(90)
front.downForceRaw=4000
rear.downForceRaw=4000
tick(6)
assert(next(forces))
assert(f.looseness(0,34,0)==1,"air gap stamped")
ge.setDrag(0)
tick(4)
assert(not next(forces))
ge.setDrag(1)
tick(6)
assert(next(forces))
ge.onVehicleResetted(123)
tick(1)
assert(not next(forces))
tick(6)
assert(next(forces))
toggle.enabled=false
tick(18)
assert(not next(forces) and f.count()==0 and not ge.status().active)
assert(util.safeCall==oldCallback)
return string.format("PASS | simulated 12m/s @60 FPS, 100 ticks, %d reports, %d stamps, %.1fN front vs %.1fN rear, %.2f%% loose snow in wheel path. Verified roof, air, drag off, reset, parent disabled.",status.reports,status.presses,-dragFront,-dragRear,100*initial)
