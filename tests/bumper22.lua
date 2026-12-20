-- Low frame and tall bumper share each bin. Probe both bumpers even
-- on a crowded chassis and track the live (deformed) positions.
local nodes,packet={},nil
local function vec(x,y,z)
  return {x=x,y=y,z=z,squaredLength=function() return x*x+y*y+z*z end}
end
local function add(x,y,z)
  local id=#nodes+1
  nodes[id]={pos=vec(x,y,z),cid=id}
end
for side=-1,1,2 do
  for sign=-1,1,2 do add(side*.8,sign*1.98,.32) end
end
for x=-4,4 do for y=-4,4 do add(.2*x,.4*y,.12) end end
v={data={nodes=nodes}}
wheels={wheels={{node1=100,node2=101}}}
playerInfo={firstPlayerSeated=true}
snowpackLayer={receiveBody=function(_,p) packet=p end}
obj={getID=function() return 7 end,getPosition=function() return vec(0,0,0) end,
  getDirectionVector=function() return vec(0,1,0) end,getVelocity=function() return vec(0,6,0) end,
  getNodePosition=function(_,id) return nodes[id].pos end,
  queueGameEngineLua=function(_,s) assert(loadstring(s))() end}
local w=dofile('src/lua/vehicle/extensions/snowpackWheels.lua')
w.setActive(true)
nodes[1].pos=vec(-.8,-1.9,.45)
w.updateGFX(.1)
assert(#packet<=24*4)
local found={}
for i=1,#packet,4 do
  local id=packet[i]
  assert(not found[id])
  found[id]=packet[i+3]
end
assert(found[1]==.45 and found[2] and found[3] and found[4],'missed bumper nodes')
return 'PASS live front and rear bumper contacts within chassis probe budget'
