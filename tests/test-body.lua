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
local h,mask,probes=0,1,0
package.loaded["snowpack/surface"]={contact=function(x,y,z) probes=probes+1; if mask==0 then return end; return h,mask end}
-- The clearance ratios below assume a level surface without drifts.
package.loaded["snowpack/powder"]={factor=function() return 1 end}
local b=require("snowpack/body")
local dirty,depth={},.15
local function reset() f.reset(); b.reset(); dirty={}; h=0; mask=1; probes=0; depth=.15 end
local function hit(x,y,z,t,id)
  return b.receive({id or 2,x,y,z},depth,dirty,t)
end
local function read(x,y) return f.displacement(x,y,h) end
local function near(a,c,eps) assert(math.abs(a-c)<=(eps or .00001),string.format("%.6f != %.6f",a,c)) end
local result={}
local function note(s,...) result[#result+1]=string.format(s,...) end
local function run(ax,bx,z)
  reset()
  hit(ax,0,z,0)
  hit(bx,0,z,1/15)
  return read(0,0),read(0,.32),read(0,-.32)
end
local low,lo1,lo2=run(-.8,.8,.04)
local rev,re1,re2=run(.8,-.8,.04)
near(low,rev); near(lo1,re1); near(lo2,re2); near(lo1,lo2)
local mid,md1,md2=run(-.8,.8,.095)
local tall,hi1,hi2=run(-.8,.8,.23)
assert(low<mid and mid<tall and tall==0)
assert(lo1>md1 and md1>hi1 and hi1==0)
assert(f.count()==0 and b.count()==0)
note("15cm powder | 4cm clearance cut %.2fcm, side berm %.2fcm, reverse identical. 9.5cm cut %.2fcm, berm %.2fcm. 23cm cut %.2fcm.",-15*low,15*lo1,-15*mid,15*md1,-15*tall)
reset()
hit(0,0,.1125,0)
near(read(0,0),-.25)
for i=1,10 do hit(0,0,.1125,i*.25) end
near(read(0,0),-.25)
hit(0,0,.075,2.7); near(read(0,0),-.5)
hit(0,0,.08,2.78); near(read(0,0),-.5)
hit(0,0,-.02,2.86); near(read(0,0),-.96)
reset()
mask=.5; hit(0,0,.08,0); near(read(0,0),0)
mask=0; hit(0,0,.03,.08); near(read(0,0),0)
h=10; mask=1; hit(0,0,9,.16); near(read(0,0),0)
hit(0,0,10.06,.24); near(read(0,0),-.6)
near(f.displacement(0,0,0),0)
reset()
hit(-4,0,.01,0); hit(4,0,.01,.067)
near(read(0,0),0)
hit(2,0,.01,.7); near(read(3,0),0)
hit(0,0,.01,.78,3); near(read(1,0),0)
b.receive({},depth,dirty,.79); hit(-2,0,.01,.84,3); near(read(-1,0),0)
assert(b.receive({},.1,dirty,1)==0)
assert(b.receive({1,3,4},.1,dirty,1)==0)
assert(b.receive({1,0/0,0,.01},.1,dirty,1)==0)
assert(b.receive({1,0,math.huge,.01},.1,dirty,1)==0)
reset()
f.press(-1,0,0,1,0,0,.24,3800,2,dirty)
local rut=read(0,0)
hit(-1,0,.06,0); hit(1,0,.06,1/15)
near(read(0,0),rut)
assert(read(0,.32)>0)
f.advance(600,600); near(read(0,.32),0); near(read(0,0),0)
note("Clearance clipping, parked refresh, masked surfaces, stacked decks, jumps, malformed input, tyre ruts and timed refill passed.")

reset()
v={data={nodes={}}}
local function add(id,x,y,z,attrs)
  local n=attrs or {}
  n.pos=vec3(x,y,z)
  n.cid=id
  v.data.nodes[id]=n
end
add(0,-.61,0,-1,{wheelID=0})
add(1,-.60,0,-.62)
add(2,.61,0,-.62)
add(3,.61,0,-1)
add(4,0,0,-1,{collision=false})
add(5,0,1,-1,{staticCollision=false})
add(6,0,-1,-1,{fixed=true})
add(7,0,0,-.925)
add(8,.10,0,-.86)
add(9,.41,.8,.5)
add(10,-.61,1,-.74)
playerInfo={firstPlayerSeated=true}
wheels={wheels={[0]={node1=1,node2=2,nodes={0,3},downForceRaw=0}}}
local vel,pos=vec3(0,12,0),vec3(0,0,1)
local t,packets,maxNodes,verify=0,0,0,true
snowpackLayer={
  receiveBody=function(id,packet)
    assert(id==13 and #packet%4==0 and #packet<=160)
    if #packet>0 then
      packets=packets+1
      maxNodes=math.max(maxNodes,#packet/4)
      if verify then
        assert(#packet==8)
        assert(packet[1]==7 and packet[5]==10)
      end
    end
    b.receive(packet,depth,dirty,t)
  end
}
obj={
  getPosition=function() return pos end, getVelocity=function() return vel end, getID=function() return 13 end,
  getNodePosition=function(_,id) return assert(v.data.nodes[id].pos) end,
  queueGameEngineLua=function(_,s) assert(loadstring(s))() end
}
local w=dofile("src/lua/vehicle/extensions/snowpackWheels.lua")
local function tick(n)
  for i=1,n do
    w.updateGFX(1/60)
    t=t+1/60
    pos=pos+vel*(1/60)
  end
end
w.setActive(true); tick(60)
assert(packets==15 and probes==30)
assert(read(0,4)<-.45 and read(-.64,4)==0)
assert(read(0,8)<-.45 and read(-.64,8)==0)
assert(read(0,1.0)>-.65)
vel=vec3(0,-12,0); pos=vec3(0,0,1.25)
w.onReset()
tick(60)
assert(b.count()==15,"tall vehicle should not push")
vel=vec3(0,0,0)
w.onReset()
packets=0
tick(60)
assert(packets==5)
playerInfo.firstPlayerSeated=false
tick(60)
assert(packets==5)
w.setActive(false)
playerInfo.firstPlayerSeated=true
tick(60)
assert(packets==5)
note("Actual Lua vehicle sender / mocked nodes: wheels, disabled collisions, non-leading bin heights omitted. 15 Hz driving and 5 Hz parked. Air and AI clear.")
reset()
verify=false
for id=20,800 do
  add(id,((id%8)-4)*.32,(math.floor(id/8)%12)*.68,-.93+.006*math.floor(id/96))
end
pos=vec3(0,0,1); vel=vec3(-7,-12,0)
w.setActive(true)
local start=os.clock()
tick(600)
local elapsed=os.clock()-start
assert(maxNodes==40 and probes<=6000)
note("Worst 40 collidable nodes: %d probes over 10s of simulated driving. %.2f ms/tick in pure Lua with mocked rays and no meshes.",probes,elapsed*1000/600)
return table.concat(result,"\n")
