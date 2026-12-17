-- No game installation needed. Exercise material ownership, load and
-- shedding in a tiny forest, including level teardown and paused time.
package.path='src/lua/ge/extensions/?.lua;'..package.path
local trees=require('snowpack/trees')
function log(_,tag,msg) error(tag..' '..msg) end
local scene,types,materials={}, {},{}
local reloads,uploads,queries=0,0,0
local temp=269
local opts={snowfall=true,intensity=1,wind=1}
package.loaded['snowWeather/settings']={values=opts}
core_environment={getTemperatureK=function() return temp end}
scenetree={
  findClassObjects=function(kind) assert(kind=='Material') return materials end,
  findObject=function(n) return scene[n] end,
  MissionGroup={addObject=function() end}
}
local function add(name,kind,map)
  local o={id=#materials+1,opacityFactor='0.73',detailOpacityMapStrength='0.47',
    opacityDetailMap=map or '/art/snowWeather/nature/leaf.png'}
  function o:getId() return self.id end
  function o:getField(key,n) assert(n==1) return self[key] end
  function o:setField(key,n,value)
    assert(n==1 and (key=='opacityFactor' or key=='detailOpacityMapStrength'))
    self[key]=value
  end
  function o:reload() reloads=reloads+1 end
  materials[o.id],types[name],scene[name]=name,kind,o
  return o
end
local leaf=add('leaf','leaf')
local bark=add('bark','bark')
local road=add('road','road')
local hidden=add('bare','bare')
local foreign=add('foreign','leaf','/trees/leaf.dds')
snowWeather_nature={getKind=function(n) return types[n] end,snowBase=function() return 1 end}
function vec3(x,y,z) return {x=x,y=y,z=z} end
function getCameraPosition() return vec3(0,0,1.8) end
function castRayStatic(pt,d,len) assert(d.z==-1) return len end
local function item(name,x)
  return {getData=function() return {getShapeFile=function() return name end} end,
    getWorldBox=function() return {minExtents=vec3(x-2,-2,0),maxExtents=vec3(x+2,2,11)} end}
end
local near={item('pine_a.dae',12),item('streetlight.dae',4)}
local function around(_,cam,r)
  assert(r<30 and cam.x==0)
  queries=queries+1
  return near
end
core_forest={getForestObject=function()
  return {getData=function() return {getItemsCircle=around} end}
end}
local spray
function createObject(kind)
  assert(kind=='ProceduralMesh')
  local o={}
  function o:registerObject(name) assert(not scene[name]) self.name=name scene[name]=self end
  function o:delete() scene[self.name]=nil self.deleted=true end
  function o:setField(f,n,v) assert(f=='collisionType' and v=='None') end
  function o:setHidden(value) self.hidden=value end
  function o:setScale(s) assert(s.z>=0 and s.z<2) end
  function o:setPosRot(x,y,z,qx,qy,qz,qw)
    assert(x>9 and z>0 and z<11 and math.abs(qz*qz+qw*qw-1)<.00001)
    self.z=z
  end
  function o:createMesh(data)
    assert(self.hidden)
    local p=data[1][1]
    assert(#p.verts==#p.normals and #p.verts==#p.uvs and #p.faces<=1200)
    for _,v in ipairs(p.faces) do assert(p.verts[v.v+1]) end
    uploads=uploads+1
  end
  spray=o
  return o
end
local function run(n,dt,depth)
  for i=1,n do
    local before=reloads
    trees.update(depth or .65,math.max(.01,dt),dt)
    assert(reloads-before<=1)
  end
  local status=trees.status()
  assert(not status.disabled)
  return status
end
local c=run(4,0)
local cold=tonumber(leaf.opacityFactor)
assert(c.materials==2 and cold>.8 and cold<1 and tonumber(bark.opacityFactor)<cold)
assert(hidden.opacityFactor=='0.73' and road.opacityFactor=='0.73' and foreign.opacityFactor=='0.73')
assert(run(120,0).loose==0 and reloads==2)
for i=1,180 do
  if run(1,1/15).falling then break end
end
assert(spray and not spray.hidden and uploads==1 and queries==1)
local z=spray.z
run(8,0)
assert(spray.z==z)
run(2,1/15)
assert(spray.z<z)
trees.hide()
assert(spray.hidden and not trees.status().falling)
c=run(40*15,1/15)
assert(c.bursts>2 and c.bursts==queries and uploads==1 and reloads==2)
temp=288
opts.snowfall=false
run(45*15,1/15)
-- Reduced holding capacity can shed the last load once during thaw.
assert(queries<=c.bursts+1 and tonumber(leaf.opacityFactor)<cold and spray.hidden)
local dry=queries
local warm=tonumber(leaf.opacityFactor)
run(45*15,1/15,.02)
assert(queries==dry and tonumber(leaf.opacityFactor)<warm)
bark.opacityFactor='0.133'
trees.reset()
assert(tonumber(leaf.opacityFactor)==.73 and tonumber(leaf.detailOpacityMapStrength)==.47)
assert(bark.opacityFactor=='0.133' and spray.deleted)
temp=269
opts.snowfall=true
local function rate(fps)
  trees.reset()
  return run(fps*60,1/fps)
end
local slow,fast=rate(8),rate(60)
assert(slow.shed==fast.shed and math.abs(slow.loose-fast.loose)<1e-6)
near={item('oak_a.dae',12),item('tree_douglasfir_dead.dae',8)}
opts.bareTrees=true
assert(rate(15).bursts==0)
near={item('tree_douglasfir_large_a.dae',12)}
assert(rate(15).bursts>0)
core_forest=nil
assert(rate(15).bursts==0)
trees.reset()
return 'PASS canopy cold/depth/thaw, bare foliage, paused time, collision masking, 8 vs 60 FPS, single mesh reuse and restore'
