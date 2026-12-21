-- Full path from a rotating JBeam mock to the persistent snow field.
-- Neither of the wheel hubs carries any load in these cases.
dofile('tools/test-mathlib.lua')
package.path='src/lua/ge/extensions/?.lua;'..package.path
package.loaded['snowpack/surface']={contact=function() return 0,1 end}
package.loaded['snowpack/powder']={factor=function() return 1 end}
local f=require('snowpack/field')
local body=require('snowpack/body')
local w=dofile('src/lua/vehicle/extensions/snowpackWheels.lua')
local nodes,forces,dirty={}, {}, {}
local function add(id,x,y,z)
  nodes[id]={cid=id,pos=vec3(x,y,z)}
end
-- Narrow high roof over a wider chassis. Additional non-collidable
-- and wheel nodes beyond the shell must never cut the snow.
local id=0
for row=-2,2 do
  for x=-1,1 do
    for level=0,2 do
      add(id,x*(level==2 and .64 or .88),row*.56,level*.64)
      id=id+1
    end
  end
end
add(80,0,0,1.53) nodes[80].collision=false
add(81,.1,0,1.56) nodes[81].staticCollision=false
add(90,-.1,0,1.7)
add(91,.1,0,1.7)
wheels={wheels={{node1=90,node2=91,downForceRaw=0}}}
v={data={nodes=nodes}}
playerInfo={firstPlayerSeated=true}
local origin,vel,rot,spin,time,reads,calls=vec3(),vec3(),quat(),vec3(),0,0,0
local activeIds
obj={
  getID=function() return 17 end,
  getPosition=function() return origin end,
  getDirectionVector=function() return rot*vec3(0,-1,0) end,
  getDirectionVectorUp=function() return rot*vec3(0,0,1) end,
  getVelocity=function() return vel end,
  getNodeMass=function() return 20 end,
  getNodeVelocityVector=function() return vel+spin end,
  getNodePosition=function(_,cid)
    reads=reads+1
    return rot*nodes[cid].pos
  end,
  queueGameEngineLua=function(_,s) assert(loadstring(s))() end,
  applyForceVectorTime=function(_,cid,u)
    if u.z>0 then forces[cid]=true end
  end
}
snowpackLayer={
  receiveBody=function(id,p)
    if #p==0 then return end
    calls=calls+1
    activeIds={}
    assert(#p<=160)
    for i=1,#p,4 do
      assert(p[i]<80 and not activeIds[p[i]])
      activeIds[p[i]]=true
    end
    local _,heights=body.receive(p,.34,dirty,time,id)
    w.support(heights)
  end,
  receive=function() error('unloaded wheel') end
}
local function step(dt)
  time=time+dt
  reads=0
  w.updateGFX(dt)
  assert(reads<=210+40)
end
local function pose(angle,h)
  f.reset() body.reset() w.onReset()
  forces,dirty={},{}
  origin,vel=vec3(0,0,h),vec3()
  rot=quatFromEuler(0,angle,0)
  step(1/60)
end
local function at(x,y) return f.displacement(x,y,0) end
w.setActive(true,true)
pose(0,.64)
assert(reads<=24 and at(0,0)==0,'upright probe cost or false contact')
local before=calls
spin=vec3(.3,0,0)
rot=quatFromEuler(0,math.pi,0)
origin.z=1.32
step(1/60)
spin=vec3()
assert(calls==before+1 and at(0,0)<-.7,'missed roof with stationary centre')
assert(at(.96,0)==0,'roof as wide as floor')
assert(next(forces),'no roof support')
for cid in pairs(forces) do assert(nodes[cid].pos.z==1.28) end
local removed=body.balance(17)
for j=1,30 do step(1/60) end
assert(math.abs(body.balance(17)-removed)<1e-6,'snow generated at rest')
for _,angle in ipairs({math.pi,math.pi/2,-math.pi/2}) do
  pose(angle,angle==math.pi and 1.32 or .92)
  local x=angle==math.pi and 0 or (rot*vec3(0,0,.32)).x
  assert(at(x,0)<-.45,'missed side or roof '..angle)
  vel=vec3(0,9,0)
  for j=1,12 do
    origin.y=j*.6
    step(1/15)
  end
  for i=0,85 do assert(at(x,i*.08)<-.3,'broken sweep '..i) end
  local moved,bank,packed=body.balance(17)
  assert(bank>0 and packed>=-1e-7 and math.abs(moved-bank-packed)<1e-6)
  origin.z=4
  origin.y=12
  step(1/15)
  assert(at(x,12)==0 and at(x,4)<-.3)
end
-- Roll from wheels via a sill to the roof while sliding. A rigid box
-- rolls about its lowest corner and only its current face bears load.
pose(0,.64)
vel=vec3(6,0,0)
for j=0,15 do
  local a=math.pi*j/15
  rot=quatFromEuler(0,a,0)
  local low=math.huge
  for cid=0,id-1 do low=math.min(low,(rot*nodes[cid].pos).z) end
  origin=vec3(j*.4,0,.03-low)
  step(1/15)
  assert(next(forces))
end
for i=0,75 do assert(at(i*.08,0)<-.10,'roll gap at '..i) end
pose(0,.64)
assert(at(0,0)==0 and not next(forces))
w.setActive(false)
return 'PASS roof, both sides, zero hub load, angular wake, 15 FPS slide, lift, volume, reset and contact budget'
