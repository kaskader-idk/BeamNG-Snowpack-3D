-- A quarter-car rig. The real vehicle extension exchanges commands with
-- the real GE extension. No native road load once the wheel rises.
dofile('tools/test-mathlib.lua')
package.path='src/lua/vehicle/?.lua;src/lua/ge/extensions/?.lua;'..package.path
package.loaded['snowWeather/settings']={values={snowLevel=1,enabled=true,modEnabled=true}}
package.loaded['snowWeather/util']={safeCall=pcall}
package.loaded['snowWeather/ground']={appliedStage=function() return 5 end}
package.loaded['snowpack/powder']={factor=function() return 1 end}
local bare=false
package.loaded['snowpack/surface']={contact=function() if not bare then return 0,1 end end}
package.loaded['snowpack/mesh']={start=function()end,reset=function()end,stats=function()end,update=function()end}
package.loaded['snowpack/clumps']={contact=function()return 0 end,reset=function()end,update=function()end,count=function()return 0 end}
scenetree={MissionGroup={}}
snowWeather_core={}
FS={fileExists=function()return true end}
function setExtensionUnloadMode()end
function log(kind,tag,msg) assert(kind~='E',msg) end
local hooked=false
function enablePhysicsStepHook() hooked=true end
extensions={load=function()end}
playerInfo={firstPlayerSeated=true}
local w={node1=0,node2=1,radius=.36,dynamicRadius=.36,wheelSpeed=0,wheelDir=1,
  coreData={propulsionTorque=0},downForceRaw=0,tireWidth=.2,treadCoef=.7}
wheels={wheels={[0]=w}}
local nodes={[0]={pos=vec3(-.12,0,0),cid=0},[1]={pos=vec3(.12,0,0),cid=1}}
v={data={nodes=nodes}}
local pos,vel,force=vec3(),vec3(),vec3()
local mass=400
local function execute(_,s) assert(loadstring(s))() end
obj={
  getPosition=function()return pos end,getVelocity=function()return vel end,getID=function()return 9 end,
  getDirectionVector=function()return vec3(0,1,0) end,
  getNodeVelocityVector=function()return vel end,getNodePosition=function(_,id)return nodes[id].pos end,
  getNodeMass=function()return mass*.5 end,queueGameEngineLua=execute,queueLuaCommand=execute,
  applyForceVector=function(_,id,f) assert(id==0 or id==1) force=force+f end,
  applyForceVectorTime=function()error('duplicate graphic-step drag')end
}
be={getPlayerVehicle=function()return obj end,getObjectByID=function()return obj end}
snowpackWheels=dofile('src/lua/vehicle/extensions/snowpackWheels.lua')
snowpackLayer=require('snowpackLayer')
local ge,vl=snowpackLayer,snowpackWheels
local dt=.0005
local function step()
  w.coreData.propulsionTorque=0
  force=vec3()
  vl.onPhysicsStep(dt)
  assert(force.z>=0 and force.z<=mass*9.81*2.151)
end
local function gfx(t)
  ge.onPreRender(t,t)
  w.downForceRaw=pos.z<=w.radius and mass*9.81 or 0
  vl.updateGFX(t)
end
local function run(width,depth,fps)
  ge.onExtensionUnloaded()
  ge.onExtensionLoaded()
  ge.setDepth(depth)
  w.tireWidth=width
  pos,vel=vec3(0,0,w.radius),vec3()
  local period=math.floor(1/dt/fps+.5)
  for i=0,5999 do
    if i%period==0 then gfx(period*dt) end
    step()
    vel.z=vel.z+(force.z/mass-9.81)*dt
    pos.z=pos.z+vel.z*dt
    if pos.z<w.radius then pos.z,vel.z=w.radius,0 end
    assert(pos.z<w.radius+.6 and vel.z<2)
  end
  assert(hooked and math.abs(vel.z)<.01)
  local lift=pos.z-w.radius
  local s=vl.tyreStatus()[0]
  assert(s and s.bed and s.normal>0)
  local volume=ge.status().tyreVolume
  assert(volume.cut>0 and volume.banks>0 and volume.packed>0)
  assert(math.abs(volume.cut-volume.banks-volume.packed)<1e-8)
  pos.y,vel.y,w.wheelSpeed=.6,10,10
  gfx(1/30) step()
  local drag=-force.y
  assert(drag>0 and math.abs(w.coreData.propulsionTorque)<.001)
  vel.y,w.wheelSpeed=0,0
  return lift,drag
end
local narrow,deep=run(.2,52,60)
local _,shallow=run(.2,10,60)
local wide,easy=run(.75,52,60)
assert(wide>narrow+.15 and shallow<deep and easy<deep)
for _,fps in ipairs({5,12,30,120}) do
  local lift,drag=run(.75,52,fps)
  assert(math.abs(lift-wide)<.004 and math.abs(drag-easy)<1)
end
assert(w.downForceRaw==0,'native load should be absent')
assert(ge.diagnose().ploughArea==0)
-- Frontal pressure is dissipative, bounded, and must disappear on
-- leaving the drift, even while the tyre continues to bear weight.
for dir=-1,1,2 do
  vel.y,w.wheelSpeed=dir*10,dir*10
  gfx(1/30)
  vl.support({},.30)
  for i=1,150 do step() end
  local response=vl.tyreStatus()[0]
  assert(response.push>400 and response.push<=2.35*mass)
  assert(-force.y*dir>=response.push and response.drag>=response.push)
  vl.support({},0)
  for i=1,10 do step() end
  assert(vl.tyreStatus()[0].push==0)
end
vel.y,w.wheelSpeed=0,0
-- Power, counter-torque and braking must still work above the asphalt.
for _,direction in ipairs({-1,1}) do
  w.wheelDir=direction
  for _,speed in ipairs({-4,4}) do
    w.wheelSpeed=speed
    gfx(1/30) step()
    assert(force.y*speed>0 and w.coreData.propulsionTorque*direction*speed<0)
    assert(math.abs(w.coreData.propulsionTorque+force.y*w.radius*direction)<.01)
  end
end
w.wheelSpeed=0
vel.x,vel.y=3,7
gfx(1/30) step()
assert(force.x<0 and force.y<0 and w.coreData.propulsionTorque>0)
vel=vec3()
pos.z=pos.z+1
local before=ge.status().presses
gfx(1/30) step()
assert(force:length()==0 and ge.status().presses==before,'airborne')
pos.z=w.radius+wide
gfx(1/30) step()
assert(force.z>0)
for i=1,460 do step() end
assert(force:length()==0,'stale response')
gfx(1/30) step()
assert(force.z>0)
bare=true gfx(1/30) step()
assert(force:length()==0,'bare ground')
bare=false gfx(1/30) step()
assert(force.z>0)
pos.x=pos.x+20
for i=1,5 do step() end
assert(force:length()==0,'stale patch across teleport')
pos.x=pos.x-20
gfx(1/30) step()
assert(force.z>0)
w.isBroken=true step()
assert(force:length()==0,'broken wheel')
w.isBroken=false gfx(1/30) step()
assert(force.z>0)
vl.onReset() step()
assert(force:length()==0,'reset')
vl.setActive(false) step()
assert(force:length()==0,'unload')

-- A soft native ground model can put the tread below the cast plane.
-- Distinguish this from a lower deck. Check pressure, disturbed snow,
-- a broader footprint spanning a rut, and the optional drag override.
local field=require('snowpack/field')
local bearing=require('snowpack/bearing')
field.reset()
local function sample(z,width,kg,spin,drag)
  return bearing.sample({.36,0,1},0,0,z,0,.52,width,kg*9.81,spin,{x=0,y=-.3,z=0},drag or 1)
end
local fresh=sample(-.12,.4,400,0)
assert(fresh and not sample(-.28,.4,400,0))
assert(sample(0,.4,700,0).sink>fresh.sink)
assert(sample(0,.4,400,8).sink>fresh.sink)
assert(sample(0,.4,400,0,0).rolling==0)
field.press(0,-1,0,0,1,0,.4,3924,0,{},5,false,.52,.52,nil,.92,nil,0,1)
local rut=sample(0,.4,400,0)
assert(rut.rolling<fresh.rolling*.4 and rut.bed<fresh.bed)
assert(sample(0,1.1,400,0).bed>rut.bed)

-- A nose-heavy vehicle must settle differently at the two axles.
local tyres=require('extensions/snowpack/tyres')
local rear={node1=2,node2=3,radius=.36,wheelSpeed=0,wheelDir=-1,coreData={},tireWidth=.4}
nodes[0].pos.y,nodes[1].pos.y=-1,-1
nodes[2],nodes[3]={pos=vec3(-.12,1,0)},{pos=vec3(.12,1,0)}
tyres.start({[0]=w,[1]=rear},nodes,{[0]=250,[1]=250,[2]=150,[3]=150},800)
local axles=tyres.status()
assert(math.abs(axles[0].load-500*9.81)<.1 and math.abs(axles[1].load-300*9.81)<.1)
for _,direction in ipairs({-1,1}) do
  vel.y=direction*5
  for _,speed in ipairs({0,3,5,12}) do
    w.wheelSpeed=speed*direction
    local _,_,_,_,_,spin=tyres.describe(0,w)
    assert(spin==direction*math.max(0,speed-5),'braking vs driven slip')
  end
end
return string.format('PASS 400 kg corner, narrow/wide lift %.3f/%.3f m, drag narrow/wide/shallow %.0f/%.0f/%.0f N, power, braking, lift-off, resets and 5-120 FPS',narrow,wide,deep,easy,shallow)
