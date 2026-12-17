dofile(assert(os.getenv("BEAMNG_HOME"),"Set BEAMNG_HOME").."/lua/common/mathlib.lua")
package.path="src/lua/ge/extensions/?.lua;"..package.path
local f=require("snowpack/field")
local depth=.3
local h,mask=0,1
package.loaded["snowpack/surface"]={contact=function(x,y,z,d) assert(d==depth); return h,mask end}
local b=require("snowpack/body")
local self=dofile("src/lua/vehicle/extensions/snowpackWheels.lua")
local out,dirty,pos,vel,t,nodes,seen,blade,tyre={},{},vec3(0,0,0),vec3(0,0,0),0,{},0,0,0
local function note(s,...) out[#out+1]=string.format(s,...) end
local function add(id,x,y,z,attrs)
  local n=attrs or {}
  n.pos,n.cid=vec3(x,y,z),id
  nodes[id]=n
end
local function read(x,y) return f.displacement(x,y,h) end
local function checkOrigin(o)
  assert(o and math.abs(o[1]-pos.x)<.001 and math.abs(o[2]-pos.y)<.001 and math.abs(o[3]-pos.z)<.001)
end
playerInfo={firstPlayerSeated=true}
wheels={wheels={}}
obj={
  getPosition=function() return pos end, getVelocity=function() return vel end, getID=function() return 13 end,
  getDirectionVector=function() return vec3(0,-1,0) end,
  getNodePosition=function(_,id) return assert(nodes[id].pos) end,
  queueGameEngineLua=function(_,s) assert(loadstring(s))() end
}
snowpackLayer={
  receiveBody=function(id,pkt,o)
    assert(id==13 and #pkt%4==0 and #pkt<=160)
    if #pkt>0 then
      checkOrigin(o)
      assert(pkt.vx==vel.x and pkt.vy==vel.y and pkt.fx==0 and pkt.fy==-1)
      seen=seen+1
      blade=0
      for i=1,#pkt,4 do if pkt[i]<0 then blade=blade+1 end end
    end
    b.receive(pkt,depth,dirty,t)
  end,
  receive=function(id,pkt,o)
    if #pkt>0 then assert(id==13 and #pkt==7); checkOrigin(o); tyre=tyre+1 end
  end,
}
local function reset()
  self.setActive(false)
  f.reset(); b.reset()
  dirty,pos,vel,t,nodes,seen,blade,tyre={},vec3(0,0,0),vec3(0,0,0),0,{},0,0,0
  v={data={nodes=nodes}}
  wheels.wheels={}
  h,mask,depth=0,1,.3
end
local function run(n,fps)
  self.setActive(true,true)
  for i=1,n do
    self.updateGFX(1/fps)
    pos=pos+vel*(1/fps)
    t=t+1/fps
  end
end
reset()
add(0,-.1,0,.4); add(1,.1,0,.4)
wheels.wheels[0]={node1=0,node2=1,downForceRaw=1000,contactMaterialID1=9876,radius=.4}
run(2,10)
assert(tyre==2)
wheels.wheels[0].downForceRaw=0
run(2,10)
assert(tyre==2)
note("Both loaded dry-asphalt contacts sent and airborne ignored, anchor validated.")
local function angled(speed,fps,height)
  reset()
  -- Generic slot attachment, sparse blade nodes, wheel IDs absent.
  add(0,-1,-2.5,height,{partPath="/slots/front/tool_snowplow"})
  add(1,1,-1.5,height,{group={"test_snowblade"}})
  for i=2,150 do add(i,(i%7-3)*.25,(i%11)*.32,.54,{partOrigin="body"}) end
  vel=vec3(0,speed,0)
  run(fps+1,fps)
  assert(blade==2)
  local y=-2+speed*.5
  local l,r=read(-1.55,y),read(1.55,y)
  if height>depth then assert(read(0,y)==0 and l==0 and r==0); return end
  local worst=-1
  for i=-12,12 do worst=math.max(worst,read(.08*i,y)) end
  assert(worst<-.75,tostring(worst))
  assert(l>0 and r>0 and (r-l)*speed<0,string.format("%g / %g",l,r))
  note("Angled blade %d m/s at %d FPS, least cut %.1f%%, banks %.1f / %.1f cm.",speed,fps,-100*worst,100*l*depth,100*r*depth)
  return l,r
end
local l1,r1=angled(-10,60,.03)
local l2,r2=angled(-10,5,.03)
assert(math.abs(l1-l2)<.06 and math.abs(r1-r2)<.1)
angled(10,10,.03)
angled(-40,5,.03)
angled(-10,10,.7)
reset()
depth=1
for i=0,3 do add(i,i%2==0 and -.8 or .8,i<2 and -1 or 1,.28) end
vel=vec3(4,0,0)
run(11,10)
for i=-12,12 do assert(read(2,i*.08)<-.55,"snow passed through a sliding sill") end
assert(read(5.5,0)>0 and read(-1.5,0)==0)
note("One metre layer, body drifting right, leading bank %.1f cm.",read(5.5,0)*100)
local parked=read(5.5,0)
vel=vec3(0,0,0)
pos=pos-vec3(.4,0,0)
run(30,10)
assert(read(5.5,0)==parked)
reset()
depth=1
for i=0,3 do add(i,i%2==0 and -.8 or .8,i<2 and -1 or 1,.28) end
run(1,60)
vel=vec3(0,-4,0)
run(1,60)
assert(seen==2,"leaving a standstill must bypass the parked throttle")
run(5,5)
for i=-10,10 do assert(read(i*.08,-2)<-.55,"gap between front corner samples") end
assert(read(-1.44,-2)>.15 and read(1.44,-2)>.15)
note("Continuous sill and front cuts at 5–10 FPS, immediate detection when leaving a standstill.")
reset()
local cfg=os.getenv('SNOW_TEST_STOCK_POINTS')
if cfg then
  local n=0
  for x,y,z in cfg:gmatch("([%d%.%-]+),([%d%.%-]+),([%d%.%-]+)") do
    add(n,tonumber(x),tonumber(y),tonumber(z),{partOrigin="md_series_ramplow"})
    n=n+1
  end
  vel=vec3(0,-12,0)
  run(13,12)
  assert(blade>=12 and blade<=16)
  local worst=-1
  for i=-21,21 do worst=math.max(worst,read(.08*i,-9)) end
  assert(worst<-.6,tostring(worst))
  assert(read(2.24,-9)>.15 and read(-2.24,-9)>.15)
  note("Stock MD-Series Ram Plow, %d collidable nodes, %d edge probes. Weakest cut %.1f%%, outer berms %.1f/%.1f cm.",n,blade,-100*worst,read(-2.24,-9)*30,read(2.24,-9)*30)
end
reset()
f.bank(-1,0,0,1,0,0,.32,.5,1.3,dirty)
local val=read(0,0)
assert(val>.2 and val<=1.3)
for x=-1,0 do for y=-1,0 do
  local tile=f.lookup(f.key(x,y))
  assert(f.read(tile,1-x*f.n-y*f.n*(f.n+1),0)==val)
end end
return table.concat(out,"\n")
