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
local vel = vec3(3,-4,2)
local nodes = {
  [0] = vec3(-0.2,0,0.4), [1] = vec3(0.2,0,0.4), [2] = vec3(-0.135,0.02,0.03),
  [3] = vec3(-0.2,2,0.4), [4] = vec3(0.2,2,0.4), [5] = vec3(0.125,2.1,0.05)
}
local w = {node1=0,node2=1,lastTreadContactNode=2,dynamicRadius=0.37,downForceRaw=4000,
  contactMaterialID1=1,contactMaterialID2=2, tireWidth=0.21, lastSlip=-2.7}
local b = {node1=3,node2=4,lastTreadContactNode=5,dynamicRadius=0.355,downForceRaw=5000,
  contactMaterialID1=3,contactMaterialID2=1,tireWidth=0.25, lastSlip=1.5}
wheels = {wheels={[0]=w,[4]=b}}
playerInfo = {firstPlayerSeated=true}
particles = {getMaterialsParticlesTable=function() return {{name="RUBBER"},{name="SNOW"},{name="snowbank"}} end}
local calls,forces = {},{}
snowpackLayer = {receive=function(id,list)
  assert(id==123 and #list%7==0)
  local byID = {}
  for i=1,#list,7 do byID[list[i]]={unpack(list,i+1,i+6)} end
  calls[#calls+1] = byID
end}
obj = {
  getID=function() return 123 end,
  getVelocity=function() return vel end,
  getNodeVelocityVector=function(self,id) assert(nodes[id]) return vel end,
  getNodePosition=function(self,id) return assert(nodes[id]) end,
  applyForceVectorTime=function(self,id,f,dt) forces[#forces+1]={id=id,f=f,dt=dt} end,
  getPosition=function(self) return vec3(12,-70,0.04) end,
  queueGameEngineLua=function(self,code) assert(loadstring(code))() end
}
local m=dofile("src/lua/vehicle/extensions/snowpackWheels.lua")
local function tick(n,dt) for i=1,n do m.updateGFX(dt or 1/60) end end
tick(2)
assert(#calls==0 and #forces==0)
m.setActive(true)
tick(1)
assert(#calls==1 and #forces==0)
assert(table.concat(calls[1][0],",")=="12,-69.98,0.07,0.21,4000,2.7")
assert(table.concat(calls[1][4],",")=="12,-67.9,0.09,0.25,5000,1.5")
w.wheelID=0
v={data={wheels={[0]={offsetFromNode=2,hubWidth=.20,wheelOffset=-.045}}}}
tick(2)
assert(math.abs(calls[#calls][0][1]-12.055)<.0001,"offset rim centre")
v=nil
calls={calls[1]}
m.resistance({[0]=0.5,[4]=0})
tick(1)
assert(#forces==2 and #calls==1)
assert(forces[1].id==0 and forces[2].id==1 and forces[1].dt==1/60)
assert(forces[1].f:distance(vec3(-24,32,0))<1e-6)
assert(forces[2].f:distance(forces[1].f)<1e-6)
forces={}
m.resistance({[4]=100})
b.downForceRaw=1e5
tick(1,0.08)
assert(#forces==2 and forces[1].id==3 and forces[2].id==4)
assert(forces[1].dt==0.05 and forces[1].f:length()<=120.0001)
tick(1,0.12)
assert(#forces==2, "stale")
forces={}
m.resistance({[4]=1})
vel=vec3(0,0,1)
tick(2)
assert(#forces==0, "stationary")
vel=vec3(-2,3,7)
w.downForceRaw=0
b.isBroken=true
local before=#calls
tick(1)
assert(#forces==0 and #calls==before+1 and not next(calls[#calls]), "airborne")
tick(4)
assert(#calls==before+1, "no repeat")
w.downForceRaw=2000
w.lastTreadContactNode=nil
tick(1)
assert(calls[#calls][0][2]==-70 and calls[#calls][0][3]==0.07, "spawn fallback")
m.resistance({[0]=1})
w.contactMaterialID2=6
tick(1)
assert(#forces==0 and not next(calls[#calls]), "dry surface")
w.contactMaterialID2=2
tick(1)
m.resistance({[0]=0.5})
playerInfo.firstPlayerSeated=false
tick(1)
assert(#forces==0 and not next(calls[#calls]),"not player")
playerInfo.firstPlayerSeated=true
tick(1)
m.resistance({[0]=0.5})
m.onReset()
assert(not next(calls[#calls]), "reset")
tick(1)
assert(#forces==0)
local hz={}
for _,fps in ipairs({30,43,50,59,60,90,120,144,240}) do
  m.onReset()
  calls={}
  tick(fps*5,1/fps)
  hz[#hz+1]=fps.."fps="..(#calls/5)
end
m.resistance({[0]=0.5})
m.setActive(false)
assert(not next(calls[#calls]),"deactivate")
before=#calls
tick(2)
assert(#forces==0 and #calls==before)
return "PASS | "..table.concat(hz,", ")
