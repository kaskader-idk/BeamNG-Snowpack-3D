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
package.loaded['snowpack/surface']={contact=function(x,y,z) return 0,1 end}
package.loaded['snowpack/powder']={factor=function() return 1 end}
local b=require("snowpack/body")
local field=require("snowpack/field")
local m=dofile("src/lua/vehicle/extensions/snowpackWheels.lua")
local nodes,kg,friction,baseSlide={}, {},{},{}
local pos,vel,force,clock=vec3(),vec3(),vec3(),0
local impulse=0
local reports,last,bodyReports,bodyPacket=0,nil,0,nil
local function add(id,x,y,z,mass)
  nodes[id]={cid=id,pos=vec3(x,y,z),frictionCoef=1.2,slidingFrictionCoef=.95}
  kg[id]=mass
  friction[id]=1.2
  baseSlide[id]=.95
end
obj={
  getPosition=function() return pos end, getVelocity=function() return vel end, getID=function() return 18 end,
  getDirectionVector=function() return vec3(0,-1,0) end,
  getNodePosition=function(_,id) return assert(nodes[id].pos) end,
  getNodeVelocityVector=function(_,id) return vel end,
  getNodeMass=function(_,id) return assert(kg[id]) end,
  queueGameEngineLua=function(_,s) assert(loadstring(s))() end,
  getNodeFrictionCoef=function(_,id) return friction[id] end,
  setNodeFrictionSlidingCoefs=function(_,id,x,y) friction[id]=x baseSlide[id]=y end,
  applyForceVectorTime=function(_,id,f,dt)
    assert(dt<=.125 and f:length()<100000)
    force=force+f
    impulse=impulse+f.z*dt
  end
}
local w
snowpackLayer={
  receive=function(_,pkt) reports=reports+1 last=pkt end,
  receiveBody=function(id,pkt)
    if #pkt==0 then return end
    bodyReports=bodyReports+1
    bodyPacket=pkt
    assert(#pkt<=160)
    local _,heights=b.receive(pkt,.6,{},clock,id)
    m.support(heights)
  end
}
playerInfo=nil
particles={getMaterialsParticlesTable=function() return {{name="RUBBER"},{name="SNOW"},{name="ICE"},{name="metal"}} end}
v={data={nodes=nodes}}
local function reset()
  m.setActive(false)
  b.reset() field.reset()
  nodes={} v.data.nodes=nodes
  kg,friction,baseSlide={}, {},{}
  pos,vel,force,clock=vec3(),vec3(),vec3(),0
  reports,bodyReports=0,0
end
local function step(dt)
  force=vec3()
  m.updateGFX(dt)
  clock=clock+dt
end
local function fall(mass,wid,fps)
  reset()
  wheels=nil
  for i=0,3 do add(i,i%2==0 and -wid or wid,i<2 and -wid or wid,0,mass*.25) end
  pos=vec3(0,0,.8)
  m.setActive(true,true,true)
  local dt=1/(fps or 60)
  for i=1,4/dt do
    impulse=0
    step(dt)
    vel.z=vel.z+impulse/mass-dt*9.81
    pos.z=pos.z+dt*vel.z
    if pos.z<=0 then pos.z,vel.z=0,0 end
    assert(pos.z<1.1 and vel.z<4)
  end
  return pos.z,bodyPacket.spring
end
local plate,spring=fall(15,.5)
local rock=fall(300,.15)
assert(plate>.40 and plate<.61 and spring>.8 and rock<.05,plate..'/'..rock)
for _,fps in ipairs({8,12,15,30}) do
  local z=fall(15,.5,fps)
  assert(math.abs(z-plate)<.025 and fall(300,.15,fps)<.05,fps..' FPS at '..z)
end
reset()
add(0,-.1,0,.35,20) add(1,.1,0,.35,20)
add(2,0,0,0,5) add(3,.1,0,0,5)
w={node1=0,node2=1,lastTreadContactNode=2,dynamicRadius=.33,downForceRaw=4000,
contactMaterialID1=1,contactMaterialID2=4,tireWidth=.18,lastSlip=0,treadNodes={2,3},nodes={2,3}}
wheels={wheels={[0]=w}}
vel=vec3(0,-10,0)
m.setActive(true,true,true)
step(1/60)
assert(reports==1 and #last==7 and bodyReports==0)
local function run(metres,mode)
  m.resistance({[0]=1},{[0]=metres},mode)
  step(1/60)
  assert(force.x==0 and force.y>0)
  return force.y
end
local low=run(.04,"easy")
assert(friction[2]>.5 and friction[2]<.7 and baseSlide[2]<.5)
local deep=run(.38,"real")
assert(friction[2]<.4)
w.tireWidth=.42 w.dynamicRadius=.6
local wide=run(.38,"real")
assert(low<wide and wide<deep and deep<=.23*w.downForceRaw)
w.contactMaterialID2=2
run(.36,"real")
assert(friction[2]==1.2 and baseSlide[2]==.95)
w.contactMaterialID2=4
run(.35,"real")
friction[2]=.04
for i=1,15 do step(1/60) end
assert(friction[2]==.04 and friction[3]==1.2)
run(.35,"real")
assert(friction[2]==.04 and friction[3]<.4)
m.setActive(false)
assert(friction[2]==.04 and friction[3]==1.2)
reset()
for i=0,17 do
  add(i*4,-1.15,i*.68,.48,6)
  add(i*4+1, 1.15,i*.68,.48,6)
  add(i*4+2,-.15,i*.68,.19,6)
  add(i*4+3, .15,i*.68,.19,6)
end
wheels={wheels={}}
vel=vec3(0,-4,0)
m.setActive(true,true,true)
step(1/60)
local l,r={},{}
for i=1,#bodyPacket,4 do
  local x,y=bodyPacket[i+1],bodyPacket[i+2]
  if x < -1 then l[#l+1]=y elseif x>1 then r[#r+1]=y end
end
assert(#l>10 and #r>10,#l..'/'..#r)
return string.format('OK, plate %.3fm, rock %.3fm; wheel drag (light/deep/wide) %.1f/%.1f/%.1f N; grip fallback and restoration, burst coexistence; bus side anchors %dL/%dR',plate,rock,low,deep,wide,#l,#r)
