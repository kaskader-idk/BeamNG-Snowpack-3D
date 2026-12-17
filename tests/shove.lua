-- #20: the wave occupies world-space field cells. Re-crossing a bank
-- cuts it again. A real grille and bumper catch a share of the same cut.
dofile("tools/test-mathlib.lua")
package.path="src/lua/ge/extensions/?.lua;"..package.path
package.loaded['snowWeather/settings']={values={bodySnow=true,bodyMelt=false}}
package.loaded['snowpack/surface']={contact=function() return 0,1 end}
package.loaded['snowpack/powder']={factor=function() return 1 end}
local body=require('snowpack/body')
local field=require('snowpack/field')
local snow=require('snowpack/clumps')
local nodes,triangles={},{}
local function panel(k,name,low,high)
  nodes[k]={pos=vec3(-.72,-1.8,low)}
  nodes[k+1]={pos=vec3(.72,-1.8,low)}
  nodes[k+2]={pos=vec3(0,-1.8,high)}
  triangles[#triangles+1]={group=name,id1=k,id2=k+1,id3=k+2}
end
panel(0,'pickup_bumper_F',.10,.42)
panel(3,'pickup_grille',.43,.68)
nodes[6]={pos=vec3(.8,-1,.3)}
local vd={wheels={[0]={node1=6,radius=.3}},nodes=nodes,triangles=triangles}
core_vehicle_manager={getVehicleData=function() return {vdata=vd} end}
function getCameraPosition() return vec3(500,500,500) end
function createObject() error('remote camera created a floating mesh') end
function log(_,_,err) error(err) end
local y=0
local v={
  getID=function() return 10 end,
  getPosition=function() return vec3(0,y+1.8,0) end,
  getVelocity=function() return vec3(0,-8,0) end,
  getDirectionVector=function() return vec3(0,-1,0) end,
  getDirectionVectorUp=function() return vec3(0,0,1) end,
  getNodePosition=function(_,id) return nodes[id].pos end
}
local dirty={}
local landed=0
local function land(_,_,_,volume) landed=landed+volume end
local function drive(i)
  y=-i*.4
  local p={0,-.72,y,.10,1,.72,y,.10,vx=0,vy=-8,fx=0,fy=-1}
  body.receive(p,.74,dirty,i*.05,10,snow.sweep)
  snow.update(v,.05,land,0)
  local cut,bank,packed,wave,caught=body.balance(10)
  local held,air=snow.inventory()
  assert(math.abs(held+air+landed-caught)<1e-8,'vehicle transfer imbalance')
  assert(math.abs(cut-bank-packed-caught)<1e-8 and packed>=0)
  return wave,caught
end
drive(0)
local wave,caught=drive(1)
assert(wave>0 and caught>0 and field.displacement(0,y-.56,0)>0,'missing advancing crest')
local previous=y-.56
for i=2,12 do drive(i) end
assert(field.displacement(0,previous,0)<0,'old crest still present behind vehicle')
assert(field.displacement(0,y-.56,0)>0,'crest did not follow cutting edge')
local status=snow.status()
assert(status.grille.amount>0 and status.nose.amount>0,'missing powder on front panels')
assert(landed>0,'no shed snow returned to ground')
assert(snow.count()==0,'no tyre stations expected')
return 'PASS world-space front wave, recut, grille and bumper transfer without tyre reports'
