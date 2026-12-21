-- Low, non-wheel collision nodes push powder only where they intersect it.
local field = require('snowpack/field')
local powder = require('snowpack/powder')
local surface = require('snowpack/surface')
local M = {}
local abs, min, max, sqrt = math.abs, math.min, math.max, math.sqrt
local vehicles, count = {}, 0

function M.reset(id)
  if id==nil then vehicles,count={},0
  elseif vehicles[id] then
    count=count-vehicles[id].pushes
    vehicles[id]=nil
  end
end
function M.count() return count end
-- Cumulative loose volume in cubic metres, per actor. Compacted snow
-- remains in the banks and under the contact patch at increased density.
function M.balance(id)
  local v = vehicles[id or false]
  if not v then return 0,0,0,0 end
  return v.removed,v.placed,v.removed-v.placed-v.captured,v.front,v.captured
end

local function finite(n)
  return type(n)=='number' and n > -1e7 and n < 1e7
end

-- Match the mesh's world-space wind ripples. A negative cut denotes a part
-- above fresh powder that may still shave the top off an existing berm.
local function clearance(x,y,z,depth)
  local h, mask = surface.contact(x,y,z,depth)
  if not h or h > z+0.08 or not mask or mask <= 0 then return end
  local thickness = depth * mask * powder.factor(x,y)
  if thickness < 0.004 or z-h > thickness + max(.05, min(.55,thickness*1.6)) then return end
  return h, min(0.96, 1 - max(0,z-h)/thickness), thickness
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
  if width > (blade and 5 or sill and 3.5 or 2.85)
      or (not blade and width<.24)
      or abs(b.h-d.h)>.7 or abs(a.h-c.h)>.7
      or offset > (blade and 2.4 or .7) then return 0 end
  local n = min(22,math.ceil(sqrt((b.cx-d.cx)^2+(b.cy-d.cy)^2)/(blade and .23 or .20)))
  local moved = 0
  for i=1,n-1 do
    local t=i/n
    moved = moved + field.push(
      lerp(a.cx,c.cx,t),lerp(a.cy,c.cy,t),lerp(a.h,c.h,t),
      lerp(b.cx,d.cx,t),lerp(b.cy,d.cy,t),lerp(b.h,d.h,t),
      lerp(a.cut,c.cut,t),lerp(b.cut,d.cut,t),dirty,true,span,
      lerp(a.thick,c.thick,t),lerp(b.thick,d.thick,t))
  end
  return moved
end

-- When a bus spawns already buried, its front and rear cross sections
-- have no previous positions to sweep from. Bridge consecutive pairs
-- only on that first contact and only between similarly aligned rows.
local function floorGap(left,right,l,r,dirty)
  local a,b,c,d=left.b,right.b,l.b,r.b
  local w1,w2=right.side-left.side,r.side-l.side
  if min(w1,w2)<.4 or max(w1,w2)>2.85 or
    max(abs(l.side-left.side),abs(r.side-right.side))>.75 or
    max(abs(a.h-c.h),abs(b.h-d.h))>.7 or
    max(l.along-left.along,r.along-right.along)>3.5 then return 0 end
  local n=math.ceil(max(w1,w2)/.20)
  local moved=0
  for i=0,n do
    local t=i/n
    moved=moved+field.push(lerp(a.cx,b.cx,t),lerp(a.cy,b.cy,t),lerp(a.h,b.h,t),
      lerp(c.cx,d.cx,t),lerp(c.cy,d.cy,t),lerp(c.h,d.h,t),
      lerp(a.cut,b.cut,t),lerp(c.cut,d.cut,t),dirty,true,5,
      lerp(a.thick,b.thick,t),lerp(c.thick,d.thick,t))
  end
  return moved
end

local function moveStep(parts,blade,fx,fy,depth,dirty,span,actor,collect)
  local n=#parts
  if n==0 then return 0 end
  local moving=false
  for i=1,n do if parts[i].push then moving=true break end end
  if not moving then return 0 end
  local sx,sy = -fy,fx
  local front,back
  for _,p in ipairs(parts) do
    p.side, p.along = p.b.x*sx+p.b.y*sy, p.b.x*fx+p.b.y*fy
    if not front or p.along>front.along then front=p end
    if not back or p.along<back.along then back=p end
  end
  table.sort(parts,bySide)
  -- The outer probes already sit at the sill. Keep most of their
  -- 12 cm cutting radius inside the vehicle, while the bank still
  -- follows the measured outer edge. Never shorten a plough blade.
  local low,high=parts[1].side,parts[n].side
  local inset=blade and 0 or min(.08,.2*(high-low))
  for _,p in ipairs(parts) do
    local offset=max(low+inset,min(high-inset,p.side))-p.side
    p.b.cx,p.b.cy=p.b.x+sx*offset,p.b.y+sy*offset
  end
  field.beginTransfer(depth,blade)
  local total, pushes, dx, dy = 0,0,0,0
  for i,p in ipairs(parts) do
    local a,b = p.a,p.b
    dx,dy = dx+b.x-a.x,dy+b.y-a.y
    if p.push then
      total = total + field.push(a.cx,a.cy,a.h,b.cx,b.cy,b.h,a.cut,b.cut,dirty,true,span,a.thick,b.thick)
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
          if width>2.85 or width>best then break end
          if width>=.24 and gap<=.7 and width+gap<best then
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
  local lo,hi = parts[1],parts[n]
  local side = (dx*sx+dy*sy)/max(len,.00001)
  local forward = (dx*fx+dy*fy)/max(len,.00001)
  if n==1 and len>.001 then sx,sy,side,forward=-dy/len,dx/len,0,1 end
  if not blade then
    local left,right=lo.side,hi.side
    for _,p in ipairs(parts) do
      if p.side-left<.08 and forward*(p.along-lo.along)>0 then lo=p end
      if right-p.side<.08 and forward*(p.along-hi.along)>0 then hi=p end
    end
  end
  local slide = side*side
  -- Join both sills on long vehicles, even during a straight run or at
  -- spawn. This fills the gaps between low floor nodes on buses.
  local outer = side>0 and hi or lo
  if not blade and n>1 and pushes>0 then
    table.sort(parts,byLength)
    local left,right,first,prevLeft,prevRight
    local start,l,r
    for _,p in ipairs(parts) do
      first=first or p.first
      if p.side-lo.side<=.4 then
        if left and (p.push or left.push) then total=total+fillEdge(left,p,dirty,span,false,true) end
        left=p
      elseif hi.side-p.side<=.4 then
        if right and (p.push or right.push) then total=total+fillEdge(right,p,dirty,span,false,true) end
        right=p
      end
    end
    if first and n>=4 then
      for i=1,n+1 do
        local p=parts[i]
        if not p or not start or p.along-start>.65 then
          if prevLeft and l then total=total+floorGap(prevLeft,prevRight,l,r,dirty) end
          prevLeft,prevRight=l,r
          start,l,r=p and p.along,p,p
        elseif p.side<l.side then l=p
        elseif p.side>r.side then r=p end
      end
    end
  end
  actor.removed=actor.removed+total
  if total < .00001 or len < .003*n then
    actor.captured=actor.captured+field.settle(total,0,collect)
    return pushes
  end
  -- First roll a wave ahead of the actual leading edge. On the next
  -- pass the blade picks this snow up again, so it travels with the tip.
  local carried = total * (blade and .91 or .81)
  local ahead = forward>=0 and 1 or -1
  local tip = ahead>0 and front or back
  local radius = blade and min(1.25,.48+depth*.7) or min(.94,.28+depth*.56)
  local cap = blade and min(.38,depth*1.35) or min(.31,depth*1.1)
  local shoulder = blade and max(0,min(.22,(depth-.35)*.3)) or 0
  -- The inner slope of a side bank starts at the sill. Ploughs still
  -- need room for the blade bevel, especially on the inside of a turn.
  local offset = blade and .25+radius+shoulder or radius*.75
  if n==1 then radius,offset,cap=.15,.32,min(.18,.37*depth) end
  local placed,wave=0,0
  local width=hi.side-lo.side
  if width>.2 and width<=(blade and 5 or 2.85) and slide<.95 then
    local r=min(.83,.37+.47*depth)
    local dist=ahead*((blade and .12 or .045)+.78*r+.4*shoulder)
    local volume=carried*(1-slide)*(blade and .62 or .67)
    local crest=blade and cap or min(.50,depth*1.35)
    local function roll(a,b,share)
      local u,v=tip.along+dist,tip.along+dist
      if blade then u,v=a.along+dist,b.along+dist end
      wave=wave+field.bank(sx*a.side+fx*u,sy*a.side+fy*u,a.b.h,
        sx*b.side+fx*v,sy*b.side+fy*v,b.b.h,r,volume*share,crest,dirty,
        a.b.thick,b.b.thick,'round')
    end
    if blade and tip.side-lo.side>.1 and hi.side-tip.side>.1 then
      roll(lo,tip,(tip.side-lo.side)/width)
      roll(tip,hi,(hi.side-tip.side)/width)
    else
      roll(lo,hi,1)
    end
    actor.front=actor.front+wave
  end
  -- Redirect any unplaced portion of the front wave to the flanks.
  -- A compacted remainder stays in the cut. Never mint new powder on
  -- an already ploughed run, on a parked vehicle or at a tile seam.
  local remaining=carried*(1-slide)-wave
  local bias = 0
  if blade then
    -- An angled edge diverts most of the powder to its trailing tip.
    bias = max(-.88,min(.88,forward*(lo.along-hi.along)*2/max(.25,hi.side-lo.side)))
  end
  local function spill(p,ox,oy,volume,target)
    local a,b = p.a,p.b
    placed=placed+field.bank(a.x+ox,a.y+oy,a.h,b.x+ox,b.y+oy,b.h,radius,volume,target,dirty,a.thick,b.thick)
  end
  spill(lo,-sx*offset,-sy*offset,.5*remaining*(1-bias),cap*min(1,1-bias*.7))
  spill(hi, sx*offset, sy*offset,.5*remaining*(1+bias),cap*min(1,1+bias*.7))
  -- A sliding sill rolls powder out along its leading flank. The remaining
  -- shelf stays in world space when the vehicle straightens or reverses.
  if slide>.025 and n>1 then
    local edge = outer.side + (side>0 and offset or -offset)
    local start,finish = back.along-.16,front.along+.16
    local flank=field.bank(sx*edge+fx*start,sy*edge+fy*start,back.b.h,
      sx*edge+fx*finish,sy*edge+fy*finish,front.b.h,radius,carried*slide,cap,dirty,back.b.thick,front.b.thick,.31)
    placed=placed+flank
    -- Once the flank is full, spill the excess around both corners.
    local share=.5*(carried*slide-flank)
    spill(back,-fx*offset,-fy*offset,share,cap)
    spill(front,fx*offset,fy*offset,share,cap)
  end
  actor.placed=actor.placed+placed+wave
  -- Use the measured travel of this section, not speed or packet
  -- cadence. Only snow actually carried into the wave or banks counts.
  actor.area=actor.area+(placed+wave)*n/len
  actor.captured=actor.captured+field.settle(total,placed+wave,collect)
  return pushes
end

-- Each pass can pick up the ridge from the previous pass. With a long
-- graphics frame, rolling the entire swept volume onto the endpoint
-- makes the ridge depend on the frame rate. Reuse measured endpoints
-- (no extra rays or uploads) and advance the whole edge together.
local function moveGroup(parts,blade,fx,fy,depth,dirty,span,actor,collect,dt)
  -- A single contact spills sideways and has no advancing front.
  local steps=#parts>=2 and min(4,math.floor(dt*60+.5)) or 1
  if steps>1 then
    local travel=0
    for _,p in ipairs(parts) do
      if p.push and not p.first then
        travel=max(travel,(p.b.x-p.a.x)^2+(p.b.y-p.a.y)^2)
      end
    end
    steps=min(steps,math.ceil(sqrt(travel)/.08))
  end
  if steps<=1 then return moveStep(parts,blade,fx,fy,depth,dirty,span,actor,collect) end
  local area=actor.area
  local moving={}
  for i,p in ipairs(parts) do
    moving[i]={a=p.a,source=p,push=p.push,first=p.first}
  end
  local pushes
  for step=1,steps do
    for _,q in ipairs(moving) do
      local a,b=q.source.a,q.source.b
      if step==steps or a==b then
        q.b=b
      else
        local t=step/steps
        q.b={x=lerp(a.x,b.x,t),y=lerp(a.y,b.y,t),h=lerp(a.h,b.h,t),
          cut=lerp(a.cut,b.cut,t),thick=lerp(a.thick,b.thick,t)}
      end
    end
    pushes=moveStep(moving,blade,fx,fy,depth,dirty,span,actor,collect)
    for _,q in ipairs(moving) do q.a,q.first=q.b,false end
  end
  -- The resistance model expects volume per metre over this report.
  actor.area=area+(actor.area-area)/steps
  return pushes
end

function M.receive(packet, depth, dirty, simClock, vehicleId, intercept)
  local key=vehicleId or false
  local actor=vehicles[key]
  if type(packet)~='table' or #packet>160 or #packet%4~=0 or not finite(depth) or depth<=0 then
    if actor then actor.paths={} end
    return 0,{},0
  end
  if not actor then
    actor={paths={},pushes=0,removed=0,placed=0,front=0,captured=0}
    vehicles[key]=actor
  end
  actor.area=0
  local spring=finite(packet.spring) and min(1,max(0,packet.spring)) or 0
  local paths,support=actor.paths,{}
  local current, body, blade = {}, {}, {}
  local vx,vy = packet.vx,packet.vy
  if not finite(vx) or not finite(vy) then vx,vy=0,0 end
  local speed = sqrt(vx*vx+vy*vy)
  -- At 60 Hz a car crawling at 1 km/h advances only 4.6 mm.
  -- Ignore suspension jitter when parked, but sweep actual slow travel.
  local stride2=speed>.10 and .004^2 or .035^2
  local fx,fy = packet.fx,packet.fy
  if not finite(fx) or not finite(fy) then fx,fy=vx,vy end
  local mag = sqrt(fx*fx+fy*fy)
  if mag<.01 then fx,fy=0,-1 else fx,fy=fx/mag,fy/mag end
  local span = 5
  for i=1,#packet,4 do
    local id,x,y,z = packet[i],packet[i+1],packet[i+2],packet[i+3]
    if finite(id) and id%1==0 and finite(x) and finite(y) and finite(z) then
      local h,cut,thick = clearance(x,y,z,depth)
      if h then
        local change = field.displacement(x,y,h)
        if id>=0 then cut=min(cut,1-.92*spring) end
        local top=h+thick*(1+change)
        -- Limit how deeply a light prop cuts fresh powder, but always
        -- support it at the actual surface left by earlier passes.
        -- Send the surface before impact for falling props. The vehicle
        -- applies force only once its live node is below the surface.
        local lead=spring>0 and .30 or .05
        if z<=top+lead then support[id]=top end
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
        if old and dist2 < stride2 and abs(cut-old.cut)<0.035 and simClock-old.time<0.24 then
          b = old
        else
          local touches = cut + change > 0.002
          -- Even if the endpoint falls in an existing rut, a moving part
          -- can cross a strip of untouched snow between two observations.
          push = touches or (not old and cut>0) or (old and dist2 >= stride2 and max(cut,old.cut)>0)
          b = {x=x,y=y,cx=x,cy=y,h=h,cut=cut,thick=thick,time=simClock}
        end
        current[id] = b
        if push or b.cut>0 then
          local list = id<0 and blade or body
          list[#list+1] = {a=old or b,b=b,push=push,first=not old}
        end
      end
    end
  end
  local called=false
  local function collect(volume)
    called=true
    return intercept(packet,support,volume)
  end
  local dt=actor.last and simClock-actor.last or 0
  actor.last=simClock
  local pushes = moveGroup(blade,true,fx,fy,depth,dirty,span,actor,nil,dt)
               + moveGroup(body,false,fx,fy,depth,dirty,span,actor,intercept and collect,dt)
  if intercept and not called then collect(0) end
  actor.paths, actor.pushes, count = current, actor.pushes+pushes, count+pushes
  return pushes,support,actor.area
end

return M
