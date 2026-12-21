-- #20: solid deposits must come from the cut or exposed precipitation.
-- Check world-space release, suspension, no double credit and true reset.
dofile("tools/test-mathlib.lua")
package.path="src/lua/ge/extensions/?.lua;"..package.path
local cfg={bodySnow=true,tyreSnow=true,bodyMelt=false,snowfall=true,intensity=1}
package.loaded['snowWeather/settings']={values=cfg}
local snow=require('snowpack/clumps')
local field=require('snowpack/field')
local nodes={}
local function node(id,x,y,z) nodes[id]={cid=id,pos=vec3(x,y,z)} end
node(0,.66,-1,.35)
node(1,.86,-1,.35)
node(2,.86,-1,.56)
nodes[2].wheelID=0
node(3,.78,-.59,.22)
node(4,-.54,-1.7,.45)
node(5,.54,-1.7,.45)
node(6,0,-1.7,.75)
node(7,-.54,-.58,1.3)
node(8,.54,-.58,1.3)
node(9,0,.4,1.3)
local vd={
  wheels={[0]={node1=0,node2=1,nodes={2},tireWidth=.21,radius=.35,hubRadius=.23}},
  nodes=nodes,triangles={{id1=4,id2=5,id3=6,group={'front_grille'}},
    {id1=7,id2=8,id3=9,group='mock_roof'}}
}
core_vehicle_manager={getVehicleData=function() return {vdata=vd} end}
local speed,origin=0,vec3(3,8,90)
local v={
  getID=function() return 11 end,
  getPosition=function() return origin end,
  getVelocity=function() return vec3(0,-speed,0) end,
  getDirectionVector=function() return vec3(0,-1,0) end,
  getDirectionVectorUp=function() return vec3(0,0,1) end,
  getNodePosition=function(_,id) return nodes[id].pos end
}
local builds=0
scenetree={findObject=function() end,MissionGroup={addObject=function() end}}
local function noop() end
function createObject(kind)
  local o={setField=noop,setScale=noop,registerObject=noop,addObject=noop}
  function o:createMesh(t)
    assert(kind=='ProceduralMesh' and self.hidden and #t[1][1].verts>0)
    builds=builds+1
  end
  function o:setHidden(value) self.hidden=value end
  function o:setPosRot(x,y,z) assert(z>90 and z<92) end
  return o
end
function log(_,_,err) error(err) end
local landed,n=0,0
local function land(x,y,z,m)
  assert(x>2 and x<5 and y<9 and z>90 and z<91 and m>0)
  landed,n=landed+m,n+1
  -- No return value. The packet must not be re-used.
end
local function tick(dt,precipitation) snow.update(v,dt,land,precipitation or 0) end
local function total()
  local held,air=snow.inventory()
  return held+air+landed
end
local function near(a,b) assert(math.abs(a-b)<1e-9,tostring(a)..' ~= '..tostring(b)) end
-- Fresh precipitation reaches parked cars without a prior wheel event.
local sheltered,rays=true,0
function castRayStatic(p,up,r)
  rays=rays+1
  assert(up.z==1)
  return sheltered and 2 or r
end
tick(0,1)
for i=1,50 do tick(.1,0) end
near(total(),0)
for i=1,60 do tick(.1,1) end
near(total(),0)
assert(rays>0 and rays<60,'uncached exposure test')
sheltered=false
for i=1,200 do tick(.1,1) end
local initial=total()
local status=snow.status()
assert(builds==2 and initial>0 and status.grille.amount>.08)
assert(status.roof.amount>status.grille.amount,'orientation ignored')
for i=1,30 do tick(.1,0) end
near(total(),initial)
-- #15: a roof grows to capacity in open sky without a wheel report.
-- Neither a game pause nor a dry interval should change its fill level.
for i=1,60 do tick(0,1) end
near(snow.status().roof.amount,status.roof.amount)
for i=1,1200 do tick(.1,.7) end
near(snow.status().roof.amount,1)
assert(builds==2,'parked car rebuilt its meshes')
snow.reset()
-- Start a separate volume balance, excluding snow shed by the grille
-- during the two-minute precipitation test.
landed,n=0,0
-- The support margin above a surface, an elevated blade and a reverse
-- pass must not supply powder to the grille.
local p={4,3,6.3,90.45,fx=0,fy=-1,vx=0,vy=-8}
tick(0,1)
near(snow.sweep(p,{[4]=90.44},1),0)
p[1]=-5
near(snow.sweep(p,{[-5]=90.9},1),0)
p[1],p.vy=4,8
near(snow.sweep(p,{[4]=90.9},1),0)
p.vy=-8
near(snow.sweep(p,{[4]=90.9},0),0)
near(total(),0)
local captured=snow.sweep(p,{[4]=90.9},1)
assert(captured>0 and captured<1)
near(total(),captured)
-- Overfilling cannot take extra mass.
near(snow.sweep(p,{[4]=90.9},1),0)
near(total(),captured)
local function contact(available)
  return snow.contact(0,3.76,7,90,.21,0,.24,1,available)
end
contact(0)
tick(0)
local removed,placed,tyre=field.press(3.76,8,90,3.76,7,90,.21,4200,0,{},5,false,.24,.24,contact)
assert(tyre>0 and tyre<=removed-placed)
captured=captured+tyre
near(total(),captured)
speed=35
for i=1,20 do contact(0) tick(.05) near(total(),captured) end
assert(builds==5 and n>0 and landed>0,'missing grille, wheel or skirt deposit')
local paused=n
for i=1,10 do tick(0,1) end
assert(paused==n)
near(total(),captured)
for i=1,220 do tick(.1) end
near(total(),captured)
near(landed,captured)
local done=n
for i=1,50 do tick(.1) end
assert(n==done and builds==5,'repeated landing or mesh rebuild')
snow.reset()
local held,air=snow.inventory()
assert(held==0 and air==0)
return 'PASS precipitation, contact depth, full reservoirs, rim/arch/grille uptake and one-shot landing'
