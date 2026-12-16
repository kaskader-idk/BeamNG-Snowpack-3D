-- Sample the static scene independently of the vehicle. Only do this when a
-- tile enters the patch, never for every vertex on a tyre update.
local M = {}
local drift=require('snowpack/powder')
local abs, min, max = math.abs, math.min, math.max
local origin, down, up = vec3(), vec3(0,0,-1), vec3(0,0,1)
local water, sea, paved, roadStage, terrain = {}, -math.huge, {}, 0

function M.prepare(stage)
  roadStage, water, sea, paved = stage, {}, -math.huge, {}
  terrain = core_terrain and core_terrain.getTerrain and core_terrain.getTerrain()
  for _, name in ipairs(scenetree.findClassObjects('WaterPlane') or {}) do
    local w = scenetree.findObject(name)
    if w then sea = max(sea, w:getPosition().z) end
  end
  for _, name in ipairs(scenetree.findClassObjects('WaterBlock') or {}) do
    local w = scenetree.findObject(name)
    if w and w.getWorldBox then
      local b = w:getWorldBox()
      local lo, hi = b.minExtents, b.maxExtents
      if lo and hi then
        water[#water+1] = {lo.x, lo.y, hi.x, hi.y, w:getPosition().z}
      end
    end
  end
end

local function pavedTerrain(p)
  if not (terrain and terrain.getMaterialIdxWs and terrain.getMaterial and terrain.getHeight) then return false end
  local h = terrain:getHeight(p)
  if not h or abs(p.z - h) > 0.15 then return false end
  local id = terrain:getMaterialIdxWs(p)
  if not id or id < 0 then return false end
  if paved[id] == nil then
    local mat = terrain:getMaterial(id)
    local gm = mat and mat.getGroundmodelName and mat:getGroundmodelName() or ''
    local name = mat and mat.getInternalName and mat:getInternalName() or ''
    local text = (gm .. ' ' .. name):lower()
    paved[id] = not not (text:find('asphalt') or text:find('concrete') or text:find('tarmac')
      or text:find('cobble') or text:find('road') or text:find('pavement'))
  end
  return paved[id]
end

local function wet(x,y,z)
  if z <= sea + 0.015 then return true end
  for _, b in ipairs(water) do
    if z <= b[5] + 0.015 and x >= b[1] and x <= b[3] and y >= b[2] and y <= b[4] then return true end
  end
  return false
end

local function roofRay(x,y,z)
  origin:set(x, y, z + 0.32)
  local ceiling = castRayStatic(origin, up, 18)
  return ceiling and ceiling >= 0 and ceiling < 18
end

-- Only spend extra rays on a ceiling hit. A narrow rail, sign or pipe
-- leaves open sky on opposite sides. A roof or an overhang still blocks
-- snow up to its edge, including the corners of a building.
local function sheltered(x,y,z)
  if not roofRay(x,y,z) then return false end
  return (roofRay(x-0.42,y,z) or roofRay(x+0.42,y,z))
    and (roofRay(x,y-0.42,z) or roofRay(x,y+0.42,z))
end

-- A soft mask where an unsnowed road meets its shoulders.
local function cover(x, y, z)
  if wet(x,y,z) or sheltered(x,y,z) then return 0 end
  if roadStage >= 5 then return 1 end
  origin:set(x, y, z)
  if roadStage < 4 and pavedTerrain(origin) then return 0 end
  if not (map and map.findClosestRoad and map.getMap) then return 1 end
  local a, b, d = map.findClosestRoad(origin, 18)
  if not (a and b and d) then return 1 end
  local data = map.getMap()
  local nodes = data and data.nodes
  if not (nodes and nodes[a] and nodes[b]) then return 1 end
  local radius = 0.5 * ((nodes[a].radius or 3) + (nodes[b].radius or 3))
  local fraction = roadStage < 3 and 0 or (roadStage == 3 and 0.25 or 0.67)
  return fraction + (1 - fraction) * min(1, max(0, (d - radius - 0.12) / 0.65))
end

-- A collision rebuild can drop terrain triangles from static ray casts
-- (observed on South Belasco after a level change). Reuse the same vertical
-- interval with the scene surface and terrain heightfield. Do not reach
-- through a bridge or build a sheet from a missing terrain sentinel.
local function recover(top,reach)
  local low=top-reach
  if be and be.getSurfaceHeightBelow then
    local h=be:getSurfaceHeightBelow(origin)
    if h and h>low and h<=top and h>-1e5 then return h end
  end
  if terrain and terrain.getHeight then
    local h=terrain:getHeight(origin)
    if h and h>low and h<=top and h>-1e5 then return h end
  end
end

local function height(x,y,hint,rise)
  local reach = 2 * rise + 1
  origin:set(x, y, hint + rise)
  local dist = castRayStatic(origin, down, reach)
  if dist and dist>=0 and dist<reach then return hint + rise - dist end
  return recover(hint+rise,reach)
end

function M.probe(x, y, hint, rise)
  local z = height(x,y,hint,rise)
  if not z then return nil,0 end
  return z, cover(x, y, z)
end

-- Look near the vehicle's deck first. An unconditional high cast can
-- land on a bridge/roof over the road. Expand only across steep grades.
function M.farProbe(x,y,hint,distance)
  local z = height(x,y,hint,4.75)
  if not z then
    local rise = min(55,1.15+0.45*distance)
    if rise>4.75 then z = height(x,y,hint,rise) end
  end
  if not z then return nil,0 end
  return z,cover(x,y,z)
end

-- Reconstruct only narrow interruptions that have matching ground on
-- opposite sides. No extrapolation across an open edge or a cliff.
-- Neighbours outside this patch are queried only for a suspect sample.
local function across(x,y,dx,dy,a,b,offA,offB,current,step)
  if offA and b then a=height(x-dx,y-dy,b,0.65) end
  if offB and a then b=height(x+dx,y+dy,a,0.65) end
  if not (a and b) or abs(a-b)>step*1.05 then return end
  local mid=(a+b)*0.5
  if not current or abs(current-mid)>step*0.68 then return mid end
end

local changes={}
function M.repair(base,powder,cells,n,step,x0,y0,depth)
  local stride,misses=n+1,0
  for j=0,n do
    for i=0,n do
      local k=j*stride+i+1
      local h=base[k]
      local l,r=i>0 and base[k-1],i<n and base[k+1]
      local s,u=j>0 and base[k-stride],j<n and base[k+stride]
      if not h then misses=misses+1 end
      if not h or (l and abs(l-h)>step*0.68) or (r and abs(r-h)>step*0.68)
        or (s and abs(s-h)>step*0.68) or (u and abs(u-h)>step*0.68) then
        local x,y=x0+i*step,y0+j*step
        local a=across(x,y,step,0,l,r,i==0,i==n,h,step)
        local b=across(x,y,0,step,s,u,j==0,j==n,h,step)
        if a and b then
          if abs(a-b)<step*0.5 then changes[k]=(a+b)*0.5 end
        elseif a or b then
          changes[k]=a or b
        end
      end
    end
  end
  -- Defer writes so a repaired point cannot seed another interpolation.
  for k,z in pairs(changes) do
    local i,j=(k-1)%stride,math.floor((k-1)/stride)
    local x,y=x0+i*step,y0+j*step
    if not base[k] then misses=misses-1 end
    local mask=(base[k] and wet(x,y,base[k])) and 0 or cover(x,y,z)
    base[k],powder[k]=z,mask*depth
    changes[k]=nil
  end
  -- Two short risers on a diagonal may exceed the old four-corner
  -- height range, even though no individual edge approaches a cliff.
  for j=1,n do
    for i=1,n do
      local k=j*stride+i+1
      local a,b,c,d=base[k-stride-1],base[k-stride],base[k-1],base[k]
      cells[(j-1)*n+i]=a and b and c and d and
        (max(a,b,c,d)-min(a,b,c,d)<step*1.12 or
          max(abs(a-b),abs(a-c),abs(d-b),abs(d-c))<step*0.92)
    end
  end
  return misses
end

-- Add wind-blown snow along changes of height and walls. Use the repaired
-- grid so a single bollard doesn't create a mound. No extra physics casts.
local function bank(h,z,p)
  if not h then return .52 end
  if roadStage>=5 and p==0 and abs(h-z)<.24 then return .68 end
  return min(1,max(0,(h-z-.24)/.54))
end
function M.scatter(base,P,n,step,x0,y0,depth)
  local stride=n+1
  for j=0,n do
    for i=0,n do
      local k=j*stride+i+1
      local z=base[k]
      if z and P[k]>0 then
        local x,y=x0+step*i,y0+step*j
        local extra=0
        if step<=.81 then
          local f=max(i>0 and bank(base[k-1],z,P[k-1]) or 0,i<n and bank(base[k+1],z,P[k+1]) or 0,
            j>0 and bank(base[k-stride],z,P[k-stride]) or 0,j<n and bank(base[k+stride],z,P[k+stride]) or 0)
          if step<.6 and f<1 then
            f=max(f,.40*max(i>1 and bank(base[k-2],z,P[k-2]) or 0,i<n-1 and bank(base[k+2],z,P[k+2]) or 0,
              j>1 and bank(base[k-stride*2],z,P[k-stride*2]) or 0,j<n-1 and bank(base[k+stride*2],z,P[k+stride*2]) or 0))
          end
          -- Avoid false hard steps at the seams of different sample grids.
          local edge=min(i,j,n-i,n-j)
          if edge>0 then extra=min(.26,.41*depth)*f*(.92+.08*math.sin(1.7*x-.8*y)) end
        end
        P[k]=P[k]*drift.factor(x,y)+extra*P[k]/depth
      end
    end
  end
end

function M.contact(x,y,tyreZ,maxDepth)
  local reach=maxDepth and max(.5,1.8*maxDepth+.09) or .5
  -- Start a little above a known contact. A high cast can hit an overhead deck.
  origin:set(x,y,tyreZ+.34)
  local distance=castRayStatic(origin,down,reach+.35)
  local z=distance and distance>=0 and distance<reach+.35 and tyreZ+.34-distance
  if not z then z=recover(tyreZ+.34,reach+.35) end
  if not z or z-tyreZ>(maxDepth and .08 or .5) or tyreZ-z>reach then return end
  local mask=cover(x,y,z)
  if mask>0 then return z,mask end
end
return M
