-- Low, non-wheel collision nodes push powder only where they intersect it.
local field = require('snowpack/field')
local powder = require('snowpack/powder')
local surface = require('snowpack/surface')
local M = {}
local abs, min, max, sqrt = math.abs, math.min, math.max, math.sqrt
local paths, count = {}, 0

function M.reset()
  paths, count = {}, 0
end
function M.count() return count end

local function finite(n)
  return type(n)=='number' and n > -1e7 and n < 1e7
end

-- Match the mesh's world-space wind ripples. A negative cut denotes a part
-- above fresh powder that may still shave the top off an existing berm.
local function clearance(x,y,z,depth)
  local h, mask = surface.contact(x,y,z,depth)
  if not h or h > z+0.08 or not mask or mask <= 0 then return end
  local thickness = depth * mask * powder.factor(x,y)
  if thickness < 0.004 or z-h > thickness * 1.4 then return end
  return h, min(0.96, 1 - max(0,z-h)/thickness)
end

local function bySide(a,b) return a.side < b.side end
local function byLength(a,b) return a.along < b.along end
local function lerp(a,b,t) return a+(b-a)*t end

-- A sparse collision mesh may have only two vertices on the cutting edge.
-- Sweep intermediate points across the *moving* edge, retaining changes to
-- angle, pitch and height. Do not span distant or broken-off components.
local function fillEdge(p,q,dirty,span,blade,sill)
  local a,b,c,d = p.a,p.b,q.a,q.b
  local width,offset = abs(q.side-p.side),abs(p.along-q.along)
  if sill then width,offset=offset,width end
  if width > (blade and 5 or sill and 3.2 or 1.61)
      or (not blade and width<.24)
      or abs(b.h-d.h)>.7 or abs(a.h-c.h)>.7
      or offset > (blade and 2.4 or .45) then return 0 end
  local n = min(22,math.ceil(sqrt((b.x-d.x)^2+(b.y-d.y)^2)/.23))
  local moved = 0
  for i=1,n-1 do
    local t=i/n
    moved = moved + field.push(
      lerp(a.x,c.x,t),lerp(a.y,c.y,t),lerp(a.h,c.h,t),
      lerp(b.x,d.x,t),lerp(b.y,d.y,t),lerp(b.h,d.h,t),
      lerp(a.cut,c.cut,t),lerp(b.cut,d.cut,t),dirty,true,span)
  end
  return moved
end

local function moveGroup(parts,blade,fx,fy,depth,dirty,span)
  local n=#parts
  if n==0 then return 0 end
  local sx,sy = -fy,fx
  local front,back
  for _,p in ipairs(parts) do
    p.side, p.along = p.b.x*sx+p.b.y*sy, p.b.x*fx+p.b.y*fy
    if not front or p.along>front.along then front=p end
    if not back or p.along<back.along then back=p end
  end
  table.sort(parts,bySide)
  local total, pushes, dx, dy = 0,0,0,0
  for i,p in ipairs(parts) do
    local a,b = p.a,p.b
    dx,dy = dx+b.x-a.x,dy+b.y-a.y
    if p.push then
      total = total + field.push(a.x,a.y,a.h,b.x,b.y,b.h,a.cut,b.cut,dirty,n>1,span)
      pushes = pushes+1
    end
    if i>1 then
      local q=parts[i-1]
      if not blade then
        -- Nodes from different axles can share a lateral coordinate.
        -- Connect each body sample to its nearest transverse neighbour
        -- on the same cross-section, never the opposite corner.
        q=nil
        local best=math.huge
        for j=i-1,1,-1 do
          local other=parts[j]
          local width,gap = p.side-other.side,abs(p.along-other.along)
          if width>1.61 or width>best then break end
          if width>=.24 and gap<=.45 and width+gap<best then
            q,best=other,width+gap
          end
        end
      end
      if q and (p.push or q.push) then
        total = total + fillEdge(q,p,dirty,span,blade)
      end
    end
  end
  local len = sqrt(dx*dx+dy*dy)
  if len < .025*n or n<2 then return pushes end
  local lo,hi = parts[1],parts[n]
  local side = (dx*sx+dy*sy)/len
  local forward = (dx*fx+dy*fy)/len
  if not blade then
    local left,right=lo.side,hi.side
    for _,p in ipairs(parts) do
      if p.side-left<.08 and forward*(p.along-lo.along)>0 then lo=p end
      if right-p.side<.08 and forward*(p.along-hi.along)>0 then hi=p end
    end
  end
  local slide = side*side
  -- The leading sill of a sideways-moving car cuts a continuous strip
  -- between sparse body nodes. Without this sweep its own snow bank
  -- would pass underneath the middle of the car on the following tick.
  local outer = side>0 and hi or lo
  if not blade and slide>.025 then
    table.sort(parts,byLength)
    local last
    for _,p in ipairs(parts) do
      if abs(p.side-outer.side)<=.45 then
        if last and (p.push or last.push) then
          total = total + fillEdge(last,p,dirty,span,false,true)
        end
        last=p
      end
    end
  end
  if total < .0005 then return pushes end
  -- A blade spreads a wider, softer berm than a door sill. Keep the
  -- deposition inside a single reachable strip on the next pass.
  local radius = blade and min(.76,.38+depth*.51) or min(.54,.18+depth*.32)
  local offset, cap = .16+radius, min(1.55,.65/depth)
  -- The rest compacts in place. Only transfer freshly displaced material,
  -- so a stationary car or an already clear run never creates a new bank.
  local carried = total * (blade and .50 or .32)
  local bias = 0
  if blade then
    -- An angled edge diverts most of the powder to its trailing tip.
    bias = max(-.88,min(.88,forward*(lo.along-hi.along)*2/max(.25,hi.side-lo.side)))
  end
  local function spill(p,sign)
    local a,b = p.a,p.b
    local ox,oy = sx*offset*sign,sy*offset*sign
    local volume = .5*carried*(1-slide)*(1+sign*bias)
    field.bank(a.x+ox,a.y+oy,a.h,b.x+ox,b.y+oy,b.h,radius,volume,cap,dirty)
  end
  spill(lo,-1)
  spill(hi,1)
  -- A sliding sill rolls powder out along its leading flank. The remaining
  -- shelf stays in world space when the vehicle straightens or reverses.
  if slide>.025 then
    local edge = outer.side + (side>0 and offset or -offset)
    local start,finish = back.along-.16,front.along+.16
    field.bank(sx*edge+fx*start,sy*edge+fy*start,back.b.h,
      sx*edge+fx*finish,sy*edge+fy*finish,front.b.h,radius,carried*slide,cap,dirty)
  end
  return pushes
end

function M.receive(packet, depth, dirty, simClock)
  if type(packet)~='table' or #packet>96 or #packet%4~=0 or not finite(depth) or depth<=0 then
    paths = {}
    return 0
  end
  local current, body, blade = {}, {}, {}
  local vx,vy = packet.vx,packet.vy
  if not finite(vx) or not finite(vy) then vx,vy=0,0 end
  local speed = sqrt(vx*vx+vy*vy)
  local fx,fy = packet.fx,packet.fy
  if not finite(fx) or not finite(fy) then fx,fy=vx,vy end
  local mag = sqrt(fx*fx+fy*fy)
  if mag<.01 then fx,fy=0,-1 else fx,fy=fx/mag,fy/mag end
  local span = 5
  for i=1,#packet,4 do
    local id,x,y,z = packet[i],packet[i+1],packet[i+2],packet[i+3]
    if finite(id) and id%1==0 and finite(x) and finite(y) and finite(z) then
      local h,cut = clearance(x,y,z,depth)
      if h then
        local old = paths[id]
        local dist2 = old and (x-old.x)^2+(y-old.y)^2 or 0
        if old then
          local dt = simClock-old.time
          local limit = min(10,max(5,speed*dt*1.3+.5))
          if dist2>limit*limit or abs(h-old.h)>1.8 or dt>0.34 or dt<0 then
            old=nil
          else
            span=max(span,limit)
          end
        end
        local b, push
        if old and dist2 < 0.035^2 and abs(cut-old.cut)<0.035 and simClock-old.time<0.24 then
          b = old
        else
          local touches = cut + field.displacement(x,y,h) > 0.002
          -- Even if the endpoint falls in an existing rut, a moving part
          -- can cross a strip of untouched snow between two observations.
          push = touches or (old and dist2 >= 0.08^2 and max(cut,old.cut)>0)
          b = {x=x,y=y,h=h,cut=cut,time=simClock}
        end
        current[id] = b
        if push or b.cut>0 then
          local list = id<0 and blade or body
          list[#list+1] = {a=old or b,b=b,push=push}
        end
      end
    end
  end
  local pushes = moveGroup(blade,true,fx,fy,depth,dirty,span)
               + moveGroup(body,false,fx,fy,depth,dirty,span)
  paths, count = current, count + pushes
  return pushes
end

return M
