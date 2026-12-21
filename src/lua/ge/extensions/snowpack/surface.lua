-- Sample the static scene independently of the vehicle. Only do this when a
-- tile enters the patch, never for every vertex on a tyre update.
local M = {}
local drift=require('snowpack/powder')
local roads=require('snowpack/roads')
local edges=require('snowpack/edges')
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
  if ceiling and ceiling >= 0 and ceiling < 18 then return ceiling+.32 end
end

-- Only perform width tests on ceiling hits. Looking for open sky on
-- *opposite* sides keeps the corners of buildings dry. A tall, narrow
-- bridge allows windblown snow under its deck. A twig hardly blocks it.
local function porous(x,y,z,r)
  local west=not roofRay(x-r,y,z)
  local east=not roofRay(x+r,y,z)
  if west and east then return true end
  local south=not roofRay(x,y-r,z)
  local north=not roofRay(x,y+r,z)
  if south and north then return true end
  if r<=1.26 then return false end
  -- At the edge of a crossing the centre of an open chord need not be
  -- the sample itself. Check asymmetric spans of the same total length.
  local short,long=.5*r,1.5*r
  if west and not roofRay(x-short,y,z) and not roofRay(x+long,y,z)
    or east and not roofRay(x+short,y,z) and not roofRay(x-long,y,z)
    or south and not roofRay(x,y-short,z) and not roofRay(x,y+long,z)
    or north and not roofRay(x,y+short,z) and not roofRay(x,y-long,z) then return true end
  -- A diagonal span can block both axes. Require continued cover along
  -- its length so that the open quadrants of a house corner stay dry.
  local d=r*.70710678
  for sign=-1,1,2 do
    local left,right=not roofRay(x-d,y-sign*d,z),not roofRay(x+d,y+sign*d,z)
    if (left or right) and roofRay(x-d,y+sign*d,z) and roofRay(x+d,y-sign*d,z) then
      if left and right or
        left and not roofRay(x-.5*d,y-sign*.5*d,z) and not roofRay(x+1.5*d,y+sign*1.5*d,z) or
        right and not roofRay(x+.5*d,y+sign*.5*d,z) and not roofRay(x-1.5*d,y-sign*1.5*d,z) then
        return true
      end
    end
  end
  return false
end
local function exposure(x,y,z,ceiling)
  if not ceiling then return 1 end
  if porous(x,y,z,.42) then return 1 end
  if porous(x,y,z,1.26) then return .72 end
  if ceiling<1.6 then return 0 end
  local reach=min(3.8,.85*ceiling)
  if porous(x,y,z,reach) then return min(.48,.16+.05*ceiling) end
  return 0
end

-- A soft mask where an unsnowed road meets its shoulders.
local function roadway(x,y,z,step)
  if roads.enabled() then return roads.profile(x,y,z,step) end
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

local function cover(x,y,z,step)
  if wet(x,y,z) then return 0 end
  local ceiling=roofRay(x,y,z)
  local light=exposure(x,y,z,ceiling)
  if light==0 then return 0,nil,ceiling end
  local m,dirt=roadway(x,y,z,step)
  return m*light,dirt,ceiling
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

-- When looking through a thin crossing, anchor the interactive layer to
-- the player's road. The extra deck is rendered separately when enough
-- adjacent samples agree. Never promote isolated branches to a snow slab.
local function layers(x,y,z,hint,nearby,step)
  if not z then return nil,0 end
  if nearby and z-hint>1.8 and z-hint<11 then
    local low=height(x,y,hint,1.45)
    if low and z-low>1.75 then
      local mask,dirt,over=cover(x,y,low,step)
      if over and mask>0 and over<z-low+.5 then return low,mask,dirt,z end
    end
  end
  local mask,dirt,over=cover(x,y,z,step)
  if nearby and over and over>1.75 and over<11 then
    -- A completely sheltered lane can still have an exposed roadway
    -- above it. Probe from above the slab, not from inside its concrete.
    local roof=height(x,y,z+over,2.4)
    if roof and roof-z>=over-.12 and not roofRay(x,y,roof) then
      return z,mask,dirt,roof
    end
    -- Deep girders and light fixtures can be the first upward hit.
    -- A second short cast can reach the pavement above them.
    roof=height(x,y,z+over,4.2)
    if roof and roof-z>1.75 and not roofRay(x,y,roof) then
      return z,mask,dirt,roof
    end
  end
  return z,mask,dirt
end
function M.probe(x, y, hint, rise)
  return layers(x,y,height(x,y,hint,rise),hint,true)
end

-- A dry lower deck needs no ground mesh. Use the exposed deck as the
-- primary render surface so its thickness, contours and drift match the
-- approaching road. Contact probes still report the dry lower level.
function M.deck(x,y,h,mask,dirt,upper,step)
  if upper and mask==0 then
    local amount,stain=roadway(x,y,upper,step)
    return upper,amount,stain
  end
  return h,mask,dirt,upper
end

-- Look near the vehicle's deck first. An unconditional high cast can
-- land on a bridge/roof over the road. Expand only across steep grades.
function M.farProbe(x,y,hint,distance,step)
  local z = height(x,y,hint,4.75)
  if not z then
    local rise = max(7.25,min(55,1.15+0.45*distance))
    z = height(x,y,hint,rise)
  end
  if not z then return nil,0 end
  return layers(x,y,z,hint,distance<65,step)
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
-- One side of a bridge rail drops to the river. A two-sided interpolation
-- will fail there. Test for real deck immediately below the rail instead.
-- Limit the extra checks to a raised edge near lower pavement.
local acrossRail=vec3()
local function underRail(x,y,h,l,r,s,u,step,interpolated)
  local lo=min(l or math.huge,r or math.huge,s or math.huge,u or math.huge)
  if h-lo<.65*step then return end
  local deck=-math.huge
  local gap=max(.38,.64*step)
  if l and h-l>gap then deck=l end
  if r and h-r>gap then deck=max(deck,r) end
  if s and h-s>gap then deck=max(deck,s) end
  if u and h-u>gap then deck=max(deck,u) end
  if h-deck>1.65 or wet(x,y,deck) then return end
  -- The rail can sit on a raised kerb even when the nearest neighbour
  -- is in the gutter. Do not widen the search towards the river.
  local z=height(x,y,deck,.23)
  if z and (z-deck>=.23 or deck-z>=min(.23,.05+step*.23)) then z=nil end
  if not (z or interpolated) then return end
  -- Solid barriers may not expose any deck directly underneath.
  -- Locate the face from the road, then sample just inside it.
  if not z or z<deck+.04 then
    local dx=deck==l and 1 or deck==r and -1 or 0
    local dy=dx==0 and (deck==s and 1 or -1) or 0
    acrossRail:set(dx,dy,0)
    origin:set(x-dx*step,y-dy*step,deck+.30)
    local d=castRayStatic(origin,acrossRail,step)
    if d and d>0 and d<step then
      local back=step-max(0,d-.035)
      local kerb=height(x-dx*back,y-dy*back,deck,.24)
      if kerb and kerb>=deck-.06 and kerb<deck+.24 and (not z or kerb>z) then return kerb end
    end
  end
  return z
end

-- After a level change a ray can pass through the approach road and
-- hit a girder just below it. Only lift a suspect low sample when both
-- height sources and a neighbour support the same strip of pavement.
local function approach(x,y,z,l,r,s,u,step)
  if not (terrain and terrain.getHeight and be and be.getSurfaceHeightBelow) then return end
  local top=z+min(.65,step)
  origin:set(x,y,top)
  local ground=terrain:getHeight(origin)
  if not ground or ground<=z+.04 or ground>top or wet(x,y,ground) then return end
  local tol=step*.32
  if not ((l and abs(l-ground)<tol) or (r and abs(r-ground)<tol)
    or (s and abs(s-ground)<tol) or (u and abs(u-ground)<tol)) then return end
  local scene=be:getSurfaceHeightBelow(origin)
  if scene and abs(scene-ground)<.03 then return scene end
end

-- Try a longer chord for a two- or three-sample stem or gap. The rim
-- needs to match on both sides. Don't project over an open ledge.
local function chord(base,k,offset,i,n,x,y,dx,dy,h,step)
  local a=i>0 and base[k-offset]
  local b=i<n and base[k+offset]
  if not a and not b and i>0 and i<n then return end
  local function at(side,dist,anchor)
    if i+side*dist>=0 and i+side*dist<=n then return base[k+side*dist*offset] end
    if anchor then return height(x+dx*side*dist,y+dy*side*dist,anchor,step*1.6) end
  end
  local first,last=1,1
  if i>0 and (not a or (h and abs(h-a)<step*.68)) then first=2 a=at(-1,2,b or a) end
  if i<n and (not b or (h and abs(h-b)<step*.68)) then last=2 b=at(1,2,a or b) end
  if i==0 and b then
    a=at(-1,1,b)
    if not a or h and abs(h-a)<step*.68 then first=2 a=at(-1,2,b) end
  end
  if i==n and a then
    b=at(1,1,a)
    if not b or h and abs(h-b)<step*.68 then last=2 b=at(1,2,a) end
  end
  if a and b and abs(a-b)<step*.49*(first+last) then
    if h and (min(abs(h-a),abs(h-b))<step*.68 or (a-h)*(b-h)<0) then return end
    local mid=a+(b-a)*first/(first+last)
    if not h or abs(mid-h)>step*.86 then return mid end
  end
end

-- A sign top can fit below the slope threshold of a 3.2 m cell.
-- Confirm matching pavement on opposite sides at a fixed world distance,
-- even when the point belongs to two tiles. Leave wider ledges intact.
local function belowTip(x,y,h,dx,dy)
  local a=height(x-dx,y-dy,h-1.1,1.3)
  if not a or h-a<.42 or h-a>2.4 then return end
  local b=height(x+dx,y+dy,h-1.1,1.3)
  if b and h-b>.42 and h-b<=2.4 and abs(a-b)<.32 then return (a+b)*.5 end
end
local function isolated(h,a,b)
  return (a and h-a>.42 and (not b or h-b>.42)) or (not a and b and h-b>.42)
end
function M.repair(base,powder,cells,n,step,x0,y0,depth,dirt)
  local stride,misses=n+1,0
  for j=0,n do
    for i=0,n do
      local k=j*stride+i+1
      local h=base[k]
      local l,r=i>0 and base[k-1],i<n and base[k+1]
      local s,u=j>0 and base[k-stride],j<n and base[k+stride]
      if not h then misses=misses+1 end
      local rim=(i==0 and base[k+2]) or (i==n and base[k-2])
      local edge=(j==0 and base[k+stride*2]) or (j==n and base[k-stride*2])
      local tip
      if step>.81 and h and (isolated(h,l,r) or isolated(h,s,u)) then
        local x,y=x0+i*step,y0+j*step
        tip=belowTip(x,y,h,.65,0) or belowTip(x,y,h,0,.65)
      end
      if tip then
        changes[k]=tip
      elseif not h or (rim and abs(rim-h)>step*1.35) or (edge and abs(edge-h)>step*1.35)
        or (l and abs(l-h)>step*0.68) or (r and abs(r-h)>step*0.68)
        or (s and abs(s-h)>step*0.68) or (u and abs(u-h)>step*0.68) then
        local x,y=x0+i*step,y0+j*step
        -- Prefer the actual deck to a chord between road and lower
        -- embankment. The latter can put the snow under the kerb.
        local a=across(x,y,step,0,l,r,i==0,i==n,h,step)
        local b=across(x,y,0,step,s,u,j==0,j==n,h,step)
        if not a and not b and step<=.81 then
          a=chord(base,k,1,i,n,x,y,step,0,h,step)
          b=chord(base,k,stride,j,n,x,y,0,step,h,step)
        end
        local deck=step<=.81 and h and underRail(x,y,h,l,r,s,u,step,a or b)
        if deck then changes[k]=deck
        elseif a and b then
          if abs(a-b)<step*0.5 then changes[k]=(a+b)*0.5 end
        elseif a or b then
          changes[k]=a or b
        end
        if h and not deck and step<=.81 then
          local z=changes[k] or h
          if max(l or z,r or z,s or z,u or z)-z>step*.55 then
            changes[k]=approach(x,y,z,l,r,s,u,step) or changes[k]
          end
        end
      end
    end
  end
  -- Defer writes so a repaired point cannot seed another interpolation.
  for k,z in pairs(changes) do
    local i,j=(k-1)%stride,math.floor((k-1)/stride)
    local x,y=x0+i*step,y0+j*step
    if not base[k] then misses=misses-1 end
    local mask,stain=cover(x,y,z,step)
    if base[k] and wet(x,y,base[k]) then mask=0 end
    if dirt then dirt[k]=stain or 0 end
    base[k],powder[k]=z,mask*depth
    changes[k]=nil
  end
  -- Two short risers on a diagonal may exceed the old four-corner
  -- height range, even though no individual edge approaches a cliff.
  local broken=false
  for j=1,n do
    for i=1,n do
      local k=j*stride+i+1
      local a,b,c,d=base[k-stride-1],base[k-stride],base[k-1],base[k]
      local valid=a and b and c and d and
        (max(a,b,c,d)-min(a,b,c,d)<step*1.12 or
          max(abs(a-b),abs(a-c),abs(d-b),abs(d-c))<step*0.92)
      cells[(j-1)*n+i]=valid
      if not valid then broken=true end
    end
  end
  if broken then edges.prune(cells,n,base) end
  return misses,broken
end

-- Add wind-blown snow along changes of height and walls. Use the repaired
-- grid so a single bollard doesn't create a mound. No extra physics casts.
local function bank(h,z)
  if not h then return .52 end
  -- Low rails let wind through. Avoid exaggerating individual curb
  -- samples as if every railing post were a continuous tall wall.
  return min(1,max(0,(h-z-.36)/1.16))
end

-- A ray starting below a ceiling returns the road and zero cover.
-- Limit the angle of the exposed lip instead of piling a wall next
-- to a flat, dry sample. Border vertices only see their common axis.
local function dry(base,P,k,z,tolerance)
  return P[k]==0 and base[k] and abs(base[k]-z)<tolerance
end
local function taper(base,P,k,z,i,j,n,step)
  local x,y=i>0 and i<n,j>0 and j<n
  local s,eps=n+1,step*.65
  if x and (dry(base,P,k-1,z,eps) or dry(base,P,k+1,z,eps))
    or y and (dry(base,P,k-s,z,eps) or dry(base,P,k+s,z,eps)) then
    return min(.47*step,.48*P[k])
  end
  if x and (i>1 and dry(base,P,k-2,z,2*eps) or i<n-1 and dry(base,P,k+2,z,2*eps))
    or y and (j>1 and dry(base,P,k-2*s,z,2*eps) or j<n-1 and dry(base,P,k+2*s,z,2*eps)) then
    return min(1.27*step,.80*P[k])
  end
end

-- A sloping curb may be hit by just one sample in every second row.
-- Spread the extra depth over the adjacent road surface, never across
-- a drop or onto bare ground. Work with unmodified input on both axes.
local function soften(base,powder,n,step)
  local stride=n+1
  local work={}
  -- A border vertex belongs to two different neighbourhoods. Its
  -- elevation must be identical on both sides of a partial cell.
  for j=1,n-1 do
    for i=1,n-1 do
      local k=j*stride+i+1
      local h=base[k]
      if h and powder[k]>.04 then
        local low,high,level,count=h,h,0,0
        for r=max(0,j-1),min(n,j+1) do
          for c=max(0,i-1),min(n,i+1) do
            local f=r*stride+c+1
            local z=base[f]
            if z then
              low,high=min(low,z),max(high,z)
              if abs(h-z)<step*.57 and powder[f]>.04 then
                level,count=level+z+powder[f],count+1
              end
            end
          end
        end
        if high-low>.35 and count>1 then
          local delta=level/count-h-powder[k]
          work[k]=max(.03,powder[k]+max(-.15,min(.075,delta*.83)))
        end
      end
    end
  end
  for k,v in pairs(work) do powder[k]=v end
end
M.soften=soften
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
          local f=max(i>0 and bank(base[k-1],z) or 0,i<n and bank(base[k+1],z) or 0,
            j>0 and bank(base[k-stride],z) or 0,j<n and bank(base[k+stride],z) or 0)
          if step<.6 and f<1 then
            f=max(f,.40*max(i>1 and bank(base[k-2],z) or 0,i<n-1 and bank(base[k+2],z) or 0,
              j>1 and bank(base[k-stride*2],z) or 0,j<n-1 and bank(base[k+stride*2],z) or 0))
          end
          -- Avoid false hard steps at the seams of different sample grids.
          local edge=min(i,j,n-i,n-j)
          if edge>0 then extra=min(.26,.41*depth)*f*(.92+.08*math.sin(1.7*x-.8*y)) end
        end
        local limit=step<=.81 and taper(base,P,k,z,i,j,n,step)
        P[k]=limit or P[k]*drift.factor(x,y)+extra*P[k]/depth
      end
    end
  end
end

function M.contact(x,y,tyreZ,maxDepth,penetration)
  local reach=maxDepth and max(.5,1.8*maxDepth+.09) or .5
  -- Start a little above a known contact. A high cast can hit an overhead deck.
  origin:set(x,y,tyreZ+.34)
  local distance=castRayStatic(origin,down,reach+.35)
  local z=distance and distance>=0 and distance<reach+.35 and tyreZ+.34-distance
  if not z then z=recover(tyreZ+.34,reach+.35) end
  if not z or z-tyreZ>(penetration or (maxDepth and .08 or .5)) or tyreZ-z>reach then return end
  local mask,dirt=cover(x,y,z)
  if mask>0 then return z,mask,dirt end
end

local trees=require('snowpack/trees')
M.updateCanopy=trees.update
M.resetCanopy=trees.reset
M.hideCanopy=trees.hide
return M
