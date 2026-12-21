-- Snowpack: live tyre and body samples, powder drag and soft support.
local M = {}
local playerPeriod, timeout = 1 / 60, 0.18
local active, anyGround, untilSample, age, idleWheels = false, false, 0, timeout, false
local snow, touching, strength = {}, {}, {}
local abs, min, max, sqrt = math.abs, math.min, math.max, math.sqrt
local underside, bodyTimer, bodySent, parked, lastSteering = {}, 0, false, false, nil
local propNodes
local shell, tilted, supportCount
local remote, mass, footprint, spring, nodeMass, ids = false, 0, 0, nil, {}, {}
local supports, supportAge = {}, 1
local covered, gripMode, fallback, slippery = {}, nil, {}, {}
local tyres, useTyres

local function finite(n)
  return type(n) == "number" and n > -1e8 and n < 1e8
end

local function anchor(origin)
  if origin and finite(origin.x) and finite(origin.y) and finite(origin.z) then
    return string.format(",{%.4f,%.4f,%.4f}",origin.x,origin.y,origin.z)
  end
  return ""
end

-- Both samples describe the same pose. Submit a single GE command when
-- they coincide, preserving the order (chassis opens a path for tyres).
local function send(data,origin,body)
  if not (body or data) then return end
  local id,at=obj:getID(),anchor(origin)
  local command=data and string.format(
    "if snowpackLayer and snowpackLayer.receive then snowpackLayer.receive(%d,{%s}%s) end",
    id,data,at) or ""
  if body then
    bodySent=body~=""
    command=string.format(
      "if snowpackLayer and snowpackLayer.receiveBody then snowpackLayer.receiveBody(%d,{%s}%s) end %s",
      id,body,at,command)
  end
  obj:queueGameEngineLua(command)
end

-- One live pose per graphics tick. Keep the fractional period at high
-- FPS and skip duplicate samples of the same pose after a long frame.
local function schedule(remaining,dt,period,wake)
  if wake or remaining==0 then return period,true end
  remaining=remaining-dt
  if remaining>1e-8 then return remaining,false end
  -- Carry at most one missed interval across a slow frame. Modulo
  -- would discard the next live pose when frame times straddle 60 Hz.
  return max(1e-9,remaining+period),true
end

local function bladeName(s)
  if type(s)~="string" then return false end
  s = string.lower(s)
  return s:find("plow",1,true) or s:find("plough",1,true) or s:find("pflug",1,true)
    or s:find("snow[_%- ]?blade") or s:find("dozer[_%- ]?blade")
end
local function bladePart(node)
  if bladeName(node.partOrigin) or bladeName(node.partPath)
      or bladeName(node.name) or bladeName(node.group) then return true end
  if type(node.group)=="table" then
    for k,g in pairs(node.group) do if bladeName(g) or bladeName(k) then return true end end
  end
end

-- A rolling prop can put any face down. Keep the usual floor probes and
-- add the support point in each nonzero direction of a 3x3x3 stencil.
-- Find these once, so a complex prop still reads at most 40+26 nodes.
local function propEnvelope(nodes, floorIds)
  local probes, seen = {}, {}
  local function take(id)
    if not seen[id] then
      probes[#probes+1]={id=id,rank=#probes+1}
      seen[id]=true
    end
  end
  for _,id in ipairs(floorIds) do take(id) end
  if #nodes<=40 then
    for _,node in ipairs(nodes) do take(node.cid) end
  else
    for x=-1,1 do for y=-1,1 do for z=-1,1 do
      if x~=0 or y~=0 or z~=0 then
        local highest,id=-math.huge
        for _,node in ipairs(nodes) do
          local p=node.pos
          local score=x*p.x+y*p.y+z*p.z
          if score>highest or (score==highest and node.cid<id) then
            highest,id=score,node.cid
          end
        end
        take(id)
      end
    end end end
  end
  return probes
end

-- Keep an envelope of real collision nodes on all six sides. Internal
-- nodes, wheels and special cutting edges must not fill a roof or door.
-- At most 2*(5*8+5*8+5*5) candidates even for a dense vehicle mod.
local function makeShell(nodes)
  local result={points={},bins={},blades={},active={}}
  local function face(u,w,d,cols,rows)
    local x0,y0,x1,y1=math.huge,math.huge,-math.huge,-math.huge
    for _,node in ipairs(nodes) do
      local x,y=node.pos[u],node.pos[w]
      x0,x1,y0,y1=min(x0,x),max(x1,x),min(y0,y),max(y1,y)
    end
    local low,high={},{}
    local sx,sy=(cols-.001)/max(.01,x1-x0),(rows-.001)/max(.01,y1-y0)
    for _,node in ipairs(nodes) do
      local p=node.pos
      local k=math.floor((p[u]-x0)*sx)+cols*math.floor((p[w]-y0)*sy)
      local a,b=low[k],high[k]
      if not a or p[d]<a.pos[d] or (p[d]==a.pos[d] and node.cid<a.cid) then low[k]=node end
      if not b or p[d]>b.pos[d] or (p[d]==b.pos[d] and node.cid<b.cid) then high[k]=node end
    end
    for _,grid in ipairs({low,high}) do
      for _,node in pairs(grid) do result.points[node.cid]={id=node.cid} end
    end
  end
  face('x','y','z',5,8)
  face('z','y','x',5,8)
  face('x','z','y',5,5)
  return result
end

-- Select low, collidable JBeam nodes once in vehicle-local rest coordinates.
-- Sampling their live world positions then follows pitch, roll and damage.
local function findUnderside()
  local nodes = v and v.data and v.data.nodes
  if not nodes then return {} end
  local skip, bins, candidates, result = {}, {}, {}, {}
  local blade, left, right = {}, math.huge, -math.huge
  local xmin,xmax,ymin,ymax = math.huge,-math.huge,math.huge,-math.huge
  for _, w in pairs(wheels and wheels.wheels or {}) do
    if w.node1 then skip[w.node1] = true end
    if w.node2 then skip[w.node2] = true end
    for _, cid in pairs(w.nodes or {}) do skip[cid] = true end
  end
  local prop, collidable = not next(skip), {}
  for _, node in pairs(nodes) do
    local p, id = node.pos, node.cid
    if finite(id) and obj.getNodeMass then
      local kg = obj:getNodeMass(id)
      if finite(kg) and kg>0 then
        mass = mass + kg
        nodeMass[id] = kg
      end
    end
    if p and finite(id) and not skip[id] and not node.wheelID and not node.fixed
      and node.collision ~= false and node.staticCollision ~= false
      and finite(p.x) and finite(p.y) and finite(p.z) then
      if bladePart(node) then
        blade[#blade+1] = node
        left, right = math.min(left,p.x),math.max(right,p.x)
      else
        collidable[#collidable+1]=node
        local col, row = math.floor(p.x / 0.32), math.floor(p.y / 0.68)
        local key = col * 1048576 + row
        xmin,xmax,ymin,ymax = min(xmin,p.x),max(xmax,p.x),min(ymin,p.y),max(ymax,p.y)
        if not bins[key] or bins[key].z > p.z then
          bins[key] = {id=id, z=p.z, x=p.x, y=p.y, col=col}
        end
      end
    end
  end
  -- Sample the actual cutting edge before the chassis, even if the plow
  -- is lifted at spawn. Negative packet IDs encode blade nodes incl. cid 0.
  if #blade>0 then
    local edge = {}
    local scale = min(15/math.max(.01,right-left),1/.22)
    for _,node in ipairs(blade) do
      local p = node.pos
      local bin = math.floor((p.x-left)*scale+.5)
      local other = edge[bin]
      if not other or p.z < other.pos.z or (p.z==other.pos.z and p.y<other.pos.y) then
        edge[bin] = node
      end
    end
    for i=0,15 do if edge[i] then result[#result+1] = -1-edge[i].cid end end
  end
  for _, node in pairs(bins) do candidates[#candidates+1] = node end
  table.sort(candidates, function(a,b) return a.z < b.z or (a.z == b.z and a.id < b.id) end)
  -- Keep the transverse cutting edge, then sample both outer sills along
  -- the full length. Long buses have many low axle and frame nodes that
  -- would otherwise exhaust the budget before reaching their bodywork.
  local span = ymax-ymin
  local budget = span>6 and 40 or min(40,#result+24)
  local seen, selected, sills = {}, {}, {}
  local function take(node)
    if #result>=budget or selected[node.id] then return end
    result[#result+1] = node.id
    selected[node.id] = true
  end
  if #candidates>0 then
    local limit = candidates[1].z + (span>6 and .78 or .52)
    local rows = max(1,min(14,math.ceil(span/.95)))
    -- A low axle often wins the entire last row. Reserve both ends of
    -- each bumper from the unbinned nodes, so the wave rolls in front
    -- of the vehicle even when the frame sits below the bumper.
    if not prop and span>1.5 then
      local tips={}
      for _,node in ipairs(collidable) do
        local p,id=node.pos,node.cid
        local gap=min(p.y-ymin,ymax-p.y)
        if gap<=.42 and p.z<=limit+.25 then
          local slot=(p.y-ymin<span*.5 and 1 or 3)+(p.x>(xmin+xmax)*.5 and 1 or 0)
          local score=p.z+gap*1.7-.12*abs(p.x-(xmin+xmax)*.5)
          local t=tips[slot]
          if not t or score<t.score or (score==t.score and id<t.id) then
            tips[slot]={id=id,score=score}
          end
        end
      end
      for i=1,4 do if tips[i] then take(tips[i]) end end
    end
    for _, node in ipairs(candidates) do
      if node.z > limit then break end
      if not seen[node.col] then take(node) seen[node.col]=true end
      local k = min(rows-1,math.floor((node.y-ymin)*rows/max(span,.01)))*2
      if node.x>=(xmin+xmax)*.5 then k=k+1 end
      node.score = node.z-.67*abs(node.x-(xmin+xmax)*.5)
      if not sills[k] or node.score<sills[k].score then sills[k]=node end
    end
    for k=0,rows*2-1 do if sills[k] then take(sills[k]) end end
    for _, node in ipairs(candidates) do
      if #result>=budget or node.z>limit then break end
      take(node)
    end
    if prop and #blade==0 then propNodes=propEnvelope(collidable,result)
    elseif not prop and obj.getDirectionVectorUp then
      shell=makeShell(collidable)
      for _,id in ipairs(result) do
        if id<0 then shell.blades[#shell.blades+1]=id end
      end
    end
  end
  for _,cid in ipairs(result) do ids[cid] = cid<0 and -1-cid or cid end
  return result
end

-- Use the current lowest face for pressure as well as cutting. Approximate
-- its area by the two triangles on either side of a long diagonal. Unlike
-- an axis-aligned box, a diagonal rod or edge never becomes a broad plate.
local function sampleProp()
  local a,b,dist=nil,nil,0
  for _,n in ipairs(propNodes) do
    local p=obj:getNodePosition(n.id)
    ids[n.id]=nil
    n.z=math.huge
    if p and p:squaredLength()<1600 then
      n.x,n.y,n.z=p.x,p.y,p.z
      if not a or n.z<a.z then a=n end
    end
  end
  underside={}
  if not a then supports={} return end
  for _,n in ipairs(propNodes) do
    if n.z<=a.z+.08 then
      local d=(n.x-a.x)^2+(n.y-a.y)^2
      if d>dist then b,dist=n,d end
    end
  end
  local left,right,columns=0,0,{}
  for _,n in ipairs(propNodes) do
    if b and n.z<=a.z+.08 then
      local area=(b.x-a.x)*(n.y-a.y)-(b.y-a.y)*(n.x-a.x)
      left,right=min(left,area),max(right,area)
    end
    if n.z<=a.z+.52 then
      -- Only the bottom of a column can carry the weight. Counting the
      -- lid of a shallow crate too would halve the spring at its base.
      local key=math.floor(n.x*12+.5)*2048+math.floor(n.y*12+.5)
      local index=columns[key]
      if not index then
        columns[key]=#underside+1
        underside[#underside+1]=n
      elseif n.z<underside[index].z then
        underside[index]=n
      end
    end
  end
  if mass>0 then
    footprint=min(16,max(.0036,.06*sqrt(dist),.5*(right-left)))
    spring=max(0,1-mass/(footprint*170))
  end
  -- Keep the original spatial spread on a level floor. When tipped,
  -- prioritise the points actually bearing the weight.
  if #underside>40 then
    table.sort(underside,function(p,q)
      local lo,other=p.z<=a.z+.08,q.z<=a.z+.08
      if lo~=other then return lo end
      return p.rank<q.rank
    end)
    for i=#underside,41,-1 do underside[i]=nil end
  end
  for _,n in ipairs(underside) do ids[n.id]=n.id end
  for id in pairs(supports) do if not ids[id] then supports[id]=nil end end
end

-- Project live positions (including damage) onto the horizontal plane.
-- On each line of sight from below only the lowest node can bear on snow.
-- Keep the same 40-contact packet budget, including any plough.
local function sampleShell(dir,up)
  local fx,fy=dir.x,dir.y
  if fx*fx+fy*fy<.20 then fx,fy=up.x,up.y end
  local len=max(.001,sqrt(fx*fx+fy*fy))
  fx,fy=fx/len,fy/len
  local x0,y0,x1,y1=math.huge,math.huge,-math.huge,-math.huge
  local cols,rows=5,math.floor((40-#shell.blades)/5)
  local bins=shell.bins
  for cid in pairs(shell.active) do shell.active[cid]=nil end
  for i=1,cols*rows do bins[i]=nil end
  for id,n in pairs(shell.points) do
    local p=obj:getNodePosition(id)
    n.valid=p and p:squaredLength()<1600
    if n.valid then
      n.x,n.y,n.z=p.x,p.y,p.z
      n.side,n.along=fx*n.y-fy*n.x,fx*n.x+fy*n.y
      x0,x1=min(x0,n.side),max(x1,n.side)
      y0,y1=min(y0,n.along),max(y1,n.along)
    end
  end
  local sx,sy=(cols-.001)/max(.01,x1-x0),(rows-.001)/max(.01,y1-y0)
  for _,n in pairs(shell.points) do
    if n.valid then
      local k=1+math.floor((n.side-x0)*sx)+cols*math.floor((n.along-y0)*sy)
      local other=bins[k]
      if not other or n.z<other.z or (n.z==other.z and n.id<other.id) then bins[k]=n end
    end
  end
  return bins,cols*rows,fx,fy
end

local function still(vel)
  if vel:squaredLength() >= .03^2 then return false end
  if shell and obj.getNodeVelocityVector then
    -- Rolling in place can leave the reference point nearly stationary.
    for i=1,min(4,#underside) do
      local u=obj:getNodeVelocityVector(ids[underside[i]])
      if u and u:squaredLength()>.01 then return false end
    end
  end
  if propNodes and obj.getNodeVelocityVector then
    -- A prop turning around its centre has little translational velocity.
    for i=1,min(2,#propNodes) do
      local u=obj:getNodeVelocityVector(propNodes[i].id)
      if u and u:squaredLength()>.01 then return false end
    end
  elseif not propNodes and underside[1] and underside[1]<0 and obj.getNodeVelocityVector then
    -- A plough can be raised or lowered while the truck is stopped.
    local u=obj:getNodeVelocityVector(-1-underside[1])
    if u and u:squaredLength()>.01 then return false end
  end
  if not remote and electrics and electrics.values then
    local steering=electrics.values.steering or electrics.values.steering_input
    if finite(steering) then
      local turning=lastSteering and abs(steering-lastSteering)>.0001
      lastSteering=steering
      if turning then return false end
    end
  end
  return true
end

local parts={}
local function emit(n,cid,p,origin)
  local x,y,z=p.x+origin.x,p.y+origin.y,p.z+origin.z
  if finite(x) and finite(y) and finite(z) then
    n=n+1
    parts[n]=string.format("%d,%.4f,%.4f,%.4f",cid,x,y,z)
  end
  return n
end
local function sampleBody(dt,vel,stationary,wake)
  if not propNodes and #underside == 0 then return end
  local rate=spring and spring>0 and 1/20 or stationary and .20
    or remote and 1/10 or playerPeriod
  local due
  bodyTimer,due=schedule(bodyTimer,dt,rate,wake)
  if not due then return end
  if propNodes then
    sampleProp()
    -- The first pose establishes a prop's spring and support area.
    if spring and spring>0 then bodyTimer=min(bodyTimer,1/20) end
  end
  local origin,n=obj:getPosition(),0
  local dir=obj.getDirectionVector and obj:getDirectionVector()
  local up=shell and obj:getDirectionVectorUp()
  -- Hysteresis keeps normal road camber and suspension travel on the
  -- cheaper floor sampler. No extra node scans during ordinary driving.
  local useShell=up and dir and up.z<(tilted and .90 or .82)
  if tilted~=useShell then supports={} tilted=useShell end
  local fx,fy=dir and dir.x,dir and dir.y
  for _, point in ipairs(tilted and shell.blades or underside) do
    if propNodes then n=emit(n,point.id,point,origin)
    else
      local p=obj:getNodePosition(ids[point])
      if p and p:squaredLength()<1600 then n=emit(n,point,p,origin) end
    end
  end
  if tilted then
    local bins,total
    bins,total,fx,fy=sampleShell(dir,up)
    for i=1,total do
      local point=bins[i]
      if point then
        n=emit(n,point.id,point,origin)
        shell.active[point.id]=point.id
      end
    end
    for id in pairs(supports) do
      if not shell.active[id] and not ids[-1-id] then supports[id]=nil end
    end
  end
  supportCount=n
  if n>0 then
    if spring then n=n+1 parts[n]=string.format("spring=%.4f",spring) end
    if finite(fx) and finite(fy) then
      n=n+1
      parts[n] = string.format("fx=%.5f,fy=%.5f",fx,fy)
    end
    if finite(vel.x) and finite(vel.y) then
      n=n+1
      parts[n] = string.format("vx=%.3f,vy=%.3f",vel.x,vel.y)
    end
  end
  return table.concat(parts,",",1,n),origin,dir
end

-- Some bridge and cobbled road meshes keep their dry ground model. Only
-- claim an unmodified tread on a confirmed patch of 3D snow. Yield to
-- native snow, ice, a puncture or another extension's friction change.
local function owned(n)
  local current=obj:getNodeFrictionCoef(n.id)
  return finite(current) and abs(current-n.applied)<.001
end
local function releaseGrip(index,w)
  local t=fallback[index]
  if not t then return end
  fallback[index]=nil
  if w and (w.isTireDeflated or w.isBroken) then return end
  for _,n in ipairs(t) do
    if owned(n) then
      obj:setNodeFrictionSlidingCoefs(n.id,n.base,n.slide)
    end
  end
end

local function grip(index,w,dt)
  if not (obj.setNodeFrictionSlidingCoefs and obj.getNodeFrictionCoef and v and v.data and v.data.nodes) then return end
  local h = age<timeout and covered[index]
  if not h or h<.008 or w.isTireDeflated or slippery[w.contactMaterialID1] or slippery[w.contactMaterialID2] then
    releaseGrip(index,w)
    return
  end
  local tread = finite(w.treadCoef) and max(0,min(1,w.treadCoef)) or .55
  local factor = gripMode=="real" and .28 or .47
  if gripMode=="tyres" or gripMode=="real" then factor=factor*(.7+.55*tread) end
  if h<.025 then factor=(1+factor)*.5 end
  local t=fallback[index]
  if t and t.factor~=factor then releaseGrip(index,w) t=nil end
  if t then
    t.check=t.check-dt
    if t.check>0 then return end
    if #t>0 and owned(t[1]) then t.check=.5 return end
    releaseGrip(index,w)
  end
  t={factor=factor,check=.5}
  for _,id in pairs(w.treadNodes or w.nodes or {}) do
    local node=v.data.nodes[id]
    if node and finite(node.frictionCoef) and node.frictionCoef>0 then
      local base=obj:getNodeFrictionCoef(id)
      if finite(base) and abs(base-node.frictionCoef)<.001 then
        local slide=finite(node.slidingFrictionCoef) and node.slidingFrictionCoef or base
        t[#t+1]={id=id,base=base,slide=slide,applied=base*factor}
        obj:setNodeFrictionSlidingCoefs(id,base*factor,slide*factor)
      end
    end
  end
  fallback[index]=t
end

local function reset()
  if tyres then tyres.reset() end
  send(next(touching) and "",nil,bodySent and "")
  for index in pairs(fallback) do releaseGrip(index,wheels and wheels.wheels and wheels.wheels[index]) end
  covered,supports,supportAge = {},{},1
  tilted,supportCount=nil,0
  bodyTimer, parked, lastSteering = 0, false, nil
  touching, strength, untilSample, age, idleWheels = {}, {}, 0, timeout, false
  if useTyres and wheels and wheels.wheels then tyres.start(wheels.wheels,v.data.nodes,nodeMass,mass) end
end

function M.setActive(enabled,acceptAllGround,nonPlayer)
  enabled = enabled == true
  acceptAllGround = acceptAllGround == true
  nonPlayer = nonPlayer == true
  if enabled == active and anyGround == acceptAllGround and remote==nonPlayer then return end
  useTyres=false
  reset()
  active, anyGround, remote = enabled, acceptAllGround, nonPlayer
  mass,footprint,spring,nodeMass,ids,propNodes = 0,0,nil,{},{},nil
  shell=nil
  underside = active and findUnderside() or {}
  if active and anyGround and not remote and mass>0 and wheels and wheels.wheels and next(wheels.wheels)
    and enablePhysicsStepHook and obj.applyForceVector and obj.getNodeVelocityVector and obj.getDirectionVector then
    if not tyres then
      tyres=require('extensions/snowpack/tyres')
      enablePhysicsStepHook()
    end
    useTyres=true
    tyres.start(wheels.wheels,v.data.nodes,nodeMass,mass)
  end
  snow,slippery = {},{}
  if active and particles and particles.getMaterialsParticlesTable then
    for id, mat in pairs(particles.getMaterialsParticlesTable()) do
      local name = string.upper(mat.name or "")
      if name == "SNOW" or name == "SNOWBANK" then snow[id] = true end
      if snow[id] or name=="ICE" or name=="MUD" or name=="WATER" then slippery[id]=true end
    end
  end
end

-- Only accept feedback for still-loaded wheels. Missing entries mean zero drag.
function M.resistance(values,depths,mode,beds)
  if not active or type(values) ~= "table" then return end
  if useTyres then tyres.receive(beds,mode) end
  strength, age, covered, gripMode = {}, 0, {}, mode
  if type(depths)=="table" then
    for index,h in pairs(depths) do
      if touching[index] and finite(h) and h>0 then covered[index]=min(h,3) end
    end
  end
  for index, value in pairs(values) do
    if touching[index] and finite(value) and value > 0 and not (useTyres and beds and beds[index]) then
      strength[index] = min(1, value)
    end
  end
end

-- Surface heights are from the last swept footprint. Compare them to the
-- live pose, and expire them before a delayed response can lift a vehicle.
function M.support(heights,section)
  if useTyres then tyres.setPlough(section,mass) end
  if not active or not (mass>0 and obj.applyForceVectorTime and obj.getNodeVelocityVector) then return end
  supports,supportAge={},0
  if type(heights)~="table" then return end
  for cid,h in pairs(heights) do
    local id
    if tilted and finite(cid) and cid>=0 then id=shell.active[cid] else id=ids[cid] end
    if id and nodeMass[id] and finite(h) then supports[id]=h end
  end
end

local function supportForces(dt,origin,vel)
  local fresh=supportAge<timeout
  supportAge=supportAge+dt
  if not fresh or not next(supports) or supportCount==0 then return end
  -- Cover slow graphics ticks for broad, light props. Keep the original
  -- short impulse for chassis nodes and never extrapolate across a stall.
  local floating=spring and spring>0
  local duration=min(dt,floating and .125 or .055)
  local z=(origin or obj:getPosition()).z
  local reference=mass/supportCount
  local lift=spring and min(20,footprint*1700/mass) or 1.4
  for id,h in pairs(supports) do
    local point=obj:getNodePosition(id)
    local dz=h-z-point.z
    if dz>0 and dz<2.8 and point:squaredLength()<1600 then
      local u=obj:getNodeVelocityVector(id)
      local speed=sqrt(u.x*u.x+u.y*u.y)
      local scale=min(1,dz*6)
      local fx,fy=0,0
      -- A freely spinning prop can dissipate energy at its sliding
      -- corners even when its centre of mass is at rest.
      if speed>.1 and (propNodes or u.x*vel.x+u.y*vel.y>0) then
        local k=-min(4.5,120*nodeMass[id]/reference)*scale*min(1,(speed-.1)/2)/speed
        fx,fy=u.x*k,u.y*k
      end
      -- Soft compressive spring with vertical damping. A heavy point load
      -- crushes the snow, a broad light panel can settle on the top.
      local push=300*dz-23*u.z
      if floating then
        -- Implicit spring and damper, including gravity at equilibrium.
        local damp=11+110*duration
        push=9.81+(110*(dz-.033)-damp*u.z)/(1+damp*duration)
      end
      local up=max(0,min(lift,push,150*nodeMass[id]/reference))
      if finite(fx) and finite(fy) and finite(up) then
        obj:applyForceVectorTime(id,vec3(fx,fy,up)*reference,duration)
      end
    end
  end
end

local function loaded(w)
  return w and not w.isBroken and w.node1 and w.node2 and finite(w.downForceRaw)
    and w.downForceRaw > 30 and (anyGround or snow[w.contactMaterialID1] or snow[w.contactMaterialID2])
end

-- A tyre alternates between its two tread edges. Project the contacting node
-- into the centre plane to prevent side-to-side jitter on successive frames.
local function patch(w,virtual,a,b)
  local mid, axis = (a + b) * 0.5, (b - a):normalized()
  if abs(axis.z) > 0.94 or axis:squaredLength() < 0.9 then return end
  -- The axle midpoint and rim centre can differ on offset wheels.
  -- Follow the JBeam pressure-wheel construction and rim deposits.
  local def = v and v.data and v.data.wheels and v.data.wheels[w.wheelID]
  if def then
    if finite(def.hubWidth) and def.hubWidth>0 then
      if def.offsetFromNode==1 then mid=a+axis*(def.hubWidth*.5)
      elseif def.offsetFromNode==2 then mid=b-axis*(def.hubWidth*.5) end
    end
    if finite(def.wheelOffset) and def.wheelOffset~=0 then mid=mid+axis*def.wheelOffset end
  end
  local radius = virtual and w.radius or w.dynamicRadius or w.radius
  if not finite(radius) or radius <= 0 then return end
  if not virtual and w.lastTreadContactNode then
    local offset = (obj:getNodePosition(w.lastTreadContactNode) - mid):projectToOriginPlane(axis)
    if offset.z < -0.3 * radius and offset:squaredLength() < 2.25 * radius * radius then
      return mid + offset
    end
  end
  -- At spawn or after a reset the engine may report load before the first
  -- collision node. Use the current compressed radius, without any lookahead.
  return mid + vec3(0, 0, -1):projectToOriginPlane(axis):normalized() * radius
end

function M.onPhysicsStep(dt)
  if useTyres then tyres.step(dt) end
end
function M.tyreStatus()
  return useTyres and tyres.status() or {}
end

local function sampling(index,w)
  return loaded(w) or (useTyres and tyres.probe(index,w))
end

local function resist(w, fraction, dt, vehicleVelocity,depth)
  local hub = (obj:getNodeVelocityVector(w.node1) + obj:getNodeVelocityVector(w.node2)) * 0.5
  local speed = sqrt(hub.x * hub.x + hub.y * hub.y)
  if not finite(speed) or speed <= 0.2 or hub.x * vehicleVelocity.x + hub.y * vehicleVelocity.y <= 0 then return end
  -- The patch pressure rises on a narrow tyre. A large wheel climbs out
  -- of fresh snow more easily. Preserve the old cap for legacy feedback.
  local coef,cap = .04,240
  if depth then
    local width=max(.06,min(1.5,tonumber(w.tireWidth) or .2))
    local r=max(.1,min(1.5,tonumber(w.dynamicRadius or w.radius) or .33))
    local load=min(1.45,max(.6,sqrt(w.downForceRaw/(55000*width*r))))
    coef=min(.23,.026+.125*load*min(1.8,depth/r))
    cap=min(1450,3800*width)
  end
  local drag = min(cap,w.downForceRaw*coef)*fraction*min(1,(speed-.2)/3)
  local force = vec3(hub.x, hub.y, 0) * (-0.5 * drag / speed)
  local duration = min(dt, 0.05)
  obj:applyForceVectorTime(w.node1, force, duration)
  obj:applyForceVectorTime(w.node2, force, duration)
end

local data,probes={},{}
function M.updateGFX(dt)
  if not active then return end
  if not remote and not (playerInfo and playerInfo.firstPlayerSeated) then
    if next(touching) or bodySent then reset() end
    return
  end
  if not finite(dt) or dt <= 0 then return end
  local vel=obj:getVelocity()
  local stationary=still(vel)
  local body,origin,dir=sampleBody(dt,vel,stationary,parked and not stationary)
  parked=stationary
  local list=wheels and wheels.wheels
  if not list then
    send(nil,origin,body)
    supportForces(dt,origin,vel)
    return
  end
  age=age+dt
  local changed,idle=false,stationary
  for index in pairs(touching) do
    if not sampling(index,list[index]) then
      releaseGrip(index,list[index])
      touching[index], strength[index], changed = nil, nil, true
    end
  end
  local moving=age<timeout and next(strength) and vel.x*vel.x+vel.y*vel.y>.04
  for index, w in pairs(list) do
    if sampling(index,w) then
      if not touching[index] then touching[index], changed = true, true end
      if loaded(w) then grip(index,w,dt) else releaseGrip(index,w) end
      if moving and strength[index] then resist(w, strength[index], dt, vel,covered[index]) end
      -- Wheelspin can continue even with a stationary chassis.
      if idle and finite(w.wheelSpeed) and abs(w.wheelSpeed)>.05 then idle=false end
    end
  end
  -- Also send changes immediately, including an empty packet after takeoff.
  -- Keep the settled tyre bed fresh enough for the suspension solver.
  local period=idle and (useTyres and 1/30 or .10) or remote and 1/15 or playerPeriod
  local due
  untilSample,due=schedule(untilSample,dt,period,changed or (idleWheels and not idle))
  idleWheels=idle
  if not due or not (changed or next(touching)) then
    send(nil,origin,body)
    supportForces(dt,origin,vel)
    return
  end
  origin=origin or obj:getPosition()
  if useTyres and not dir then dir=obj:getDirectionVector() end
  local n,np=0,0
  for index in pairs(touching) do
    local w = list[index]
    -- Both contact position and wheel heading use this exact hub pose.
    local a,b=obj:getNodePosition(w.node1),obj:getNodePosition(w.node2)
    local load,slip,radius,fx,fy,spin
    if useTyres then load,slip,radius,fx,fy,spin=tyres.describe(index,w,a,b,dir) end
    local raw=loaded(w)
    local pos = (load or raw) and patch(w,load and not raw,a,b)
    if pos then
      pos = origin + pos
      if finite(pos.x) and finite(pos.y) and finite(pos.z) then
        local width = finite(w.tireWidth) and w.tireWidth > 0 and min(w.tireWidth, 1.5) or 0.2
        if load then
          np=np+1
          probes[np]=string.format("[%d]={%.4f,%.5f,%.5f,%.3f}",index,radius,fx,fy,spin)
        end
        slip=slip or (finite(w.lastSlip) and abs(w.lastSlip) or 0)
        n=n+1
        data[n] = string.format("%d,%.4f,%.4f,%.4f,%.3f,%.1f,%.2f",
          index, pos.x, pos.y, pos.z, width, load or w.downForceRaw, slip)
      end
    end
  end
  if np>0 then n=n+1 data[n]="tyres={"..table.concat(probes,",",1,np).."}" end
  send(table.concat(data,",",1,n),origin,body)
  supportForces(dt,origin,vel)
end

M.onReset = reset
M.onSetClusterPosRelRot = reset
M.onPlayersChanged = reset
function M.onExtensionUnloaded() useTyres=false reset() end
return M
