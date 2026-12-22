-- Snow poles (#26). Simulate an asymmetric road graph and camera streaming.
package.path='src/lua/ge/extensions/?.lua;'..package.path
function vec3(x,y,z)
  return {x=x,y=y,z=z,set=function(p,a,b,c) p.x,p.y,p.z=a,b,c end}
end
local function road(points,both)
  local nodes={}
  for i,p in ipairs(points) do
    nodes[i]={pos=vec3(p[1],p[2],0),radius=p[3] or 3.5,links={}}
    if i>1 then
      local a,b=i-1,i
      if i%2==0 then a,b=b,a end
      nodes[a].links[b]={}
      if both then nodes[b].links[a]={} end
    end
  end
  return nodes
end
local function positions(nodes,sites)
  local out={}
  require('snowpack/roadside').plan(nodes,sites,function(x,y,z,nx,ny,r)
    out[#out+1]={x=x,y=y,z=z,nx=nx,ny=ny,r=r}
  end,function()end)
  return out
end
local line=road({{0,0},{9,0},{30,0},{43,0},{50,0},{100,0},{110,0},{150,0}},true)
local posts=positions(line)
assert(#posts==7)
for i,p in ipairs(posts) do
  assert(p.x==20*i-5 and p.nx==0 and p.ny==(-1)^(i+1),'lost phase at short link')
end
-- Lower drivability on mountain dirt roads must not break the row.
local dirt=road({{0,0,3.75},{40,0,3.75},{100,0,2.75}})
dirt[2].links[1].drivability=.3
dirt[2].links[3].drivability=.5
local trail=positions(dirt)
assert(#trail==5 and trail[2].ny==-1 and trail[3].ny==1)
dirt[2].links[1].drivability=.1
assert(#positions(dirt)==3)
local bend=positions(road({{0,0,3},{40,0,5},{40,40,5}}))
assert(#bend==4 and bend[1].r==3.5 and bend[2].r==4.5)
assert(bend[3].x==40 and bend[3].y==10 and bend[3].nx==-1 and bend[4].nx==1)
local ring=road({{0,0},{50,0},{50,50},{0,50}})
ring[4].links[1]={}
local loop=positions(ring)
assert(#loop==10)
for i,p in ipairs(loop) do
  local q=loop[i%#loop+1]
  assert(((p.x-25)*p.nx+(p.y-25)*p.ny)*((q.x-25)*q.nx+(q.y-25)*q.ny)<0,'loop seam')
end
local rural={name='fields',customFields={values={speedLimit=22}}}
-- Two carriageways, different link lengths, opposite directions.
local dual=road({{0,0},{100,0}})
dual[2].links[1].oneWay=true
dual[3]={pos=vec3(0,9,0),radius=3.5,links={[4]={oneWay=true}}}
dual[4]={pos=vec3(45,9,0),radius=3.5,links={[5]={oneWay=true}}}
dual[5]={pos=vec3(100,9,0),radius=3.5,links={}}
local shoulders=positions(dual)
assert(#shoulders==5,'duplicate carriageway rows')
for _,p in ipairs(shoulders) do
  assert((p.y==0 and p.ny<0) or (p.y==9 and p.ny>0),'median post')
end
for i=3,5 do dual[i].pos.z=5 end
assert(#positions(dual)==10,'merged two different decks')
for i=3,5 do dual[i].pos.z=0 end
dual[2].links[1].oneWay=false
assert(#positions(dual)==5,'duplicate row at parallel spur')
local sites={getZonesForPosition=function(_,p)
  if p.x<25 then return {rural} end
  if p.x<50 then return {rural,{name='levels.west_coast_usa.zones.south_belasco'}} end
  if p.x<75 then return {{customFields={tags={residential=true}}}} end
  if p.x<100 then return {{customFields={values={vehicleGroup='city_italy'}}}} end
  if p.x<125 then return {{customFields={values={speedLimit=13.4}}}} end
  return {}
end}
local ends=positions(line,sites)
assert(#ends==2 and ends[1].x==15 and ends[2].x==135)
local fork=road({{0,0},{55,0},{150,0}})
fork[4]={pos=vec3(55,35,0),radius=3,links={[2]={type='private'}}}
local split=positions(fork)
assert(#split==6 and split[3].x==75 and split[3].ny==1,'junction gap or private driveway')
local grid=road({{0,0},{30,0},{50,0},{70,0},{90,0},{110,0},{140,0}})
for i=2,6 do
  grid[i+6]={pos=vec3(grid[i].pos.x,35,0),radius=3,links={[i]={type='private'}}}
end
assert(#positions(grid)==0,'dense urban road grid')
local meshes,casts,deleted,uploads={},0,0,0
package.loaded['snowpack/polemesh']={
  create=function(points)
    local obj={points=points}
    function obj:setHidden(hide) self.hidden=hide end
    function obj:delete() assert(meshes[self]) meshes[self]=nil deleted=deleted+1 end
    meshes[obj]=true
    uploads=uploads+1
    return obj
  end,
  reset=function()assert(not next(meshes))end
}
local cam=vec3(0,0,0)
function getCameraPosition()return cam end
map={getMap=function()return {nodes=line}end}
function castRayStatic(pt,d,len)
  casts=casts+1
  if d.z>0 then return pt.x==35 and 3.5 or len end
  if pt.x==55 and pt.y~=0 then return len end
  if pt.x==75 and math.abs(pt.y)>3.7 then return pt.z-.74 end
  return pt.z
end
local poles=require('snowpack/poles')
local function run()
  for i=1,16 do poles.update(cam,190) end
end
run()
assert(poles.status().planned==7 and poles.status().visible==5,'tunnel or open edge')
local n,builds=casts,uploads
run()
assert(n==casts and builds==uploads,'stationary camera re-probed')
poles.hide(true)
for obj in pairs(meshes) do
  assert(obj.hidden)
  for _,p in ipairs(obj.points) do
    local margin=p.x==75 and .08 or .32
    assert(math.abs(p.y)==3.5+margin and p.z==0)
  end
end
poles.hide(false)
for obj in pairs(meshes) do assert(not obj.hidden) end
cam.x=800
run()
assert(not next(meshes) and poles.status().visible==0)
cam.x=0
run()
assert(poles.status().visible==5)
poles.reset(true)
assert(uploads==deleted and poles.status().planned==0)
return 'PASS alternating sides, spacing, widths, ring, zones, driveway, tunnel, batching, collision mask and cleanup'
