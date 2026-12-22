-- Stream visual snow markers in small batches. Only probe the ground when
-- a batch enters view. The graph walk is shared by all camera positions.
local M={}
local roadside=require('snowpack/roadside')
local render=require('snowpack/polemesh')
local floor,min,max,abs=math.floor,math.min,math.max,math.abs
local size=80
local cells,live={},{}
local source,zones,job,lastX,lastY,lastRange
local count,total,objects=0,0,0
local origin,down,up=vec3(),vec3(0,0,-1),vec3(0,0,1)
local function key(i,j) return i*1048576+j end

local function remove(k,t)
  if t.mesh then t.mesh:delete() objects=objects-1 end
  count=count-t.n
  live[k]=nil
end
function M.reset(full)
  for k,t in pairs(live) do remove(k,t) end
  cells,source,zones,job,lastX={},nil,nil,nil,nil
  total=0
  render.reset(full)
end
function M.hide(value)
  for _,t in pairs(live) do
    if t.mesh then t.mesh:setHidden(value) end
  end
end
function M.status()
  return {visible=count,planned=total,batches=objects,planning=job~=nil}
end

local function add(x,y,z,nx,ny,r)
  local k=key(floor(x/size),floor(y/size))
  local bucket=cells[k]
  if not bucket then bucket={} cells[k]=bucket end
  bucket[#bucket+1]={x=x,y=y,z=z,nx=nx,ny=ny,r=r}
  total=total+1
end
local function plan()
  local budget=0
  roadside.plan(source,zones,add,function()
    budget=budget+1
    if budget>=640 then budget=0 coroutine.yield() end
  end)
end

local function ground(x,y,h)
  origin:set(x,y,h+1.25)
  local dist=castRayStatic(origin,down,2.5)
  if dist and dist>=0 and dist<2.5 then return origin.z-dist end
  if be and be.getSurfaceHeightBelow then
    local z=be:getSurfaceHeightBelow(origin)
    if z and abs(z-h)<1.25 then return z end
  end
end
local function shoulder(p,h,margin)
  local offset=p.r+margin
  local x,y=p.x+p.nx*offset,p.y+p.ny*offset
  local z=ground(x,y,h)
  if not z or abs(z-h)>.35+.065*p.r then return end
  -- Stay out of parallel lanes, slip roads and unmapped junction mouths.
  if map.findClosestRoad then
    origin:set(x,y,z)
    local a,b,d=map.findClosestRoad(origin,offset)
    if a and b and d and d<p.r-.12 then
      local u,v=source[a],source[b]
      if u and v and d<max(u.radius or 0,v.radius or 0)+.10 then return end
    end
  end
  return {x=x,y=y,z=z}
end
local function anchor(p)
  -- A tunnel roof over the centre line or a missing road deck rules
  -- out this position. Never project a pole onto the valley below.
  local h=ground(p.x,p.y,p.z)
  if not h then return end
  origin:set(p.x,p.y,h+.45)
  local roof=castRayStatic(origin,up,7)
  if roof and roof>=0 and roof<7 then return end
  -- If the probe hit a guardrail, try either side of it on the verge.
  return shoulder(p,h,.32) or shoulder(p,h,.08) or shoulder(p,h,.68)
end
local function load(k,points)
  local batch={}
  for i=1,#points do
    local p=anchor(points[i])
    if p then batch[#batch+1]=p end
  end
  local mesh=#batch>0 and render.create(batch) or nil
  live[k]={mesh=mesh,n=#batch}
  count=count+#batch
  if mesh then objects=objects+1 end
end

function M.update(p,range)
  local data=map and map.getMap and map.getMap()
  local nodes=data and data.nodes
  local sites=gameplay_city and gameplay_city.getSites and gameplay_city.getSites()
  if nodes~=source or sites~=zones then
    if source then M.reset(false) end
    if not nodes or not next(nodes) then return end
    source,zones=nodes,sites
    job=coroutine.create(plan)
  end
  if job then
    local ok,err=coroutine.resume(job)
    if not ok then error(err) end
    if coroutine.status(job)~='dead' then return end
    job=nil
  end
  if total==0 then return end
  local position=core_camera and core_camera.getPosition or getCameraPosition
  local cam=position and position() or p
  local x,y=cam.x,cam.y
  if lastX and range==lastRange and (x-lastX)^2+(y-lastY)^2<64 then return end
  local extent=range+size*.72
  local closest,dist,wanted=nil,math.huge,{}
  for i=floor((x-extent)/size),floor((x+extent)/size) do
    for j=floor((y-extent)/size),floor((y+extent)/size) do
      local k=key(i,j)
      if cells[k] then
        local d=((i+.5)*size-x)^2+((j+.5)*size-y)^2
        if d<=extent*extent then
          wanted[k]=true
          if not live[k] and d<dist then closest,dist=k,d end
        end
      end
    end
  end
  for k,t in pairs(live) do if not wanted[k] then remove(k,t) end end
  if closest then
    load(closest,cells[closest])
    lastX=nil
  else
    lastX,lastY,lastRange=x,y,range
  end
end
return M
