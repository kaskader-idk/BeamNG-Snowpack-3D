-- #20: prop motion through the actual vehicle sender and GE snow field.
dofile('tools/test-mathlib.lua')
package.path='src/lua/ge/extensions/?.lua;'..package.path
package.loaded['snowpack/surface']={contact=function() return 0,1 end}
package.loaded['snowpack/powder']={factor=function() return 1 end}
local field=require('snowpack/field')
local body=require('snowpack/body')
local traffic=require('snowpack/traffic')
local sender=dofile('src/lua/vehicle/extensions/snowpackWheels.lua')
local nodes,pose,dirty={}, {}, {}
local origin,vel,spin=vec3(0,0,.69),vec3(),vec3()
local t,reads,calls=0,0,0
local packet,forces=nil,{}
local friction={}
local kg=40
v={data={nodes=nodes}}
wheels=nil
playerInfo=nil
obj={
  getID=function() return 17 end,
  getActive=function() return true end,
  getJBeamFilename=function() return 'crate' end,
  getWheelCount=function() return 0 end,
  getPosition=function() return origin end,
  getVelocity=function() return vel end,
  getNodeVelocityVector=function() return vel+spin end,
  getDirectionVector=function() return vec3(0,-1,0) end,
  getNodePosition=function(_,id) reads=reads+1 return pose[id] end,
  getNodeMass=function() return kg end,
  applyForceVectorTime=function(_,id,f) forces[id]=f.z friction[id]=f.x end,
  queueGameEngineLua=function(_,s) assert(loadstring(s))() end,
  queueLuaCommand=function(_,s) assert(loadstring(s))() end
}
be={getObjectCount=function() return 1 end,getObject=function() return obj end,
    getObjectByID=function() return obj end}
snowpackWheels=sender
extensions={load=function(name) assert(name=='snowpackWheels') end}
snowpackLayer={
  receive=function() error('prop generated tyre contacts') end,
  receiveBody=function(id,p)
    if #p==0 then return end
    assert(id==17 and #p<=160)
    calls=calls+1
    packet=p
    local _,heights=body.receive(p,.25,dirty,t,id)
    sender.support(heights)
  end
}
local function tick(dt)
  reads,forces=0,{}
  t=t+dt
  sender.updateGFX(dt)
end
for id=0,7 do
  local p=vec3(id%2==0 and -.48 or .48,id%4<2 and -.4 or .4,id<4 and -.6 or .6)
  nodes[id]={pos=p,cid=id}
  pose[id]=p
end
nodes[8]={cid=8,pos=vec3(0,0,-.8),collision=false}
traffic.update(.1,99,vec3(),false)
assert(traffic.get(17),'wheel-less props should work with AI disabled')
tick(.016)
assert(#packet==16 and packet.spring==0 and forces[0]>0)
-- Turn the box over about its stationary centre. Only the former top
-- touches the surface, and stale support below the old base must expire.
for id=0,7 do
  local p=nodes[id].pos
  pose[id]=vec3(-p.x,p.y,-p.z)
end
spin=vec3(.2,0,0)
origin.z=.62
tick(.016)
assert(calls==2 and #packet==16 and forces[4]>0 and not forces[0])
assert(friction[4]<0,'a spinning prop should lose energy at its sliding corners')
for i=1,#packet,4 do assert(packet[i]>=4 and packet[i]<8) end
vel,spin=vec3(0,-9,0),vec3()
for i=1,4 do origin=origin+vel/6 tick(1/6) end
for i=1,58 do
  assert(field.displacement(0,-i*.08,0)<-.6,'gap in the sliding track')
end
local removed,placed,packed=body.balance(17)
assert(placed>0 and removed>0 and math.abs(removed-packed-placed)<1e-6)
traffic.reset()
assert(not traffic.get(17) and body.count()==0)

-- A light flat plate turns onto an edge. A diagonal edge spans both
-- world axes but its bearing area is still small.
for id=4,8 do nodes[id]=nil end
kg,origin,vel=5,vec3(8,0,.02),vec3()
for id=0,3 do
  pose[id]=vec3(nodes[id].pos.x,nodes[id].pos.y,0)
  nodes[id].pos=pose[id]
end
sender.setActive(true,true,true)
tick(.05)
assert(packet.spring>.8)
for id=0,3 do
  local x=nodes[id].pos.x/math.sqrt(2)
  pose[id]=vec3(x,x,id<2 and 0 or .8)
end
tick(.05)
assert(packet.spring==0 and #packet==8)
sender.setActive(false)

-- A shallow crate must be supported by its base, not its lid.
for id=0,7 do
  pose[id]=vec3(nodes[id%4].pos.x,nodes[id%4].pos.y,id<4 and 0 or .2)
  nodes[id]={pos=pose[id],cid=id}
end
origin=vec3(12,0,.2)
sender.setActive(true,true,true)
tick(.05)
assert(#packet==16 and packet.spring>.6 and forces[0]>kg*2*9.81)
sender.setActive(false)

-- A large prop must not trigger unbounded live node queries or GE packets.
for id=0,999 do
  pose[id]=vec3(id%25*.12,math.floor(id/25)*.12,0)
  nodes[id]={pos=pose[id],cid=id}
end
origin=vec3(0,0,12)
sender.setActive(true,true,true)
tick(.1)
assert(reads<=66 and #packet<=160 and #packet>0 and not next(forces))
sender.setActive(false)
return 'PASS #20 rotated props, AI off, 6 FPS sliding, support face change and bounded node budget'
