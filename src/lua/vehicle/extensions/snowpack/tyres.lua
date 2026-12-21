-- Virtual snow contact supplements the normal BeamNG road collision.
-- GE owns the terrain. Vehicle Lua owns the short-lived force response.
local M={}
local abs,max,min,sqrt=math.abs,math.max,math.min,math.sqrt
local tyres,active,elapsed,age={},false,0,1
local plough,target,ploughAge=0,0,1
local function finite(n)
  return type(n)=='number' and n > -1e7 and n < 1e7
end

function M.reset()
  tyres,active,elapsed,age={},false,0,1
  plough,target,ploughAge=0,0,1
end

-- Cross-section of snow actually pushed by the body (m²). Divide the
-- resulting pressure load among the wheels by their static weight share.
function M.setPlough(section,mass)
  ploughAge=0
  target=finite(section) and mass>0 and max(0,min(.002,section/mass)) or 0
  if target==0 then plough=0 end
end

-- Distribute the vehicle's weight using its resting centre of mass and
-- axle positions. Do not feed the native road load back into the spring:
-- it goes to zero precisely when the snow is carrying the entire car.
function M.start(list,nodes,masses,mass)
  M.reset()
  local n,cy,mid=0,0,0
  for id,kg in pairs(masses) do
    local node=nodes[id]
    if node and node.pos then cy=cy+kg*node.pos.y end
  end
  for i,w in pairs(list) do
    local a,b=nodes[w.node1],nodes[w.node2]
    if a and b and w.coreData and finite(w.wheelDir) and abs(w.wheelDir)==1
      and finite(w.radius) and w.radius>=.10 and w.radius<=1.8
      and finite(w.tireWidth) and w.tireWidth>=.05 and w.hasTire~=false then
      local y=(a.pos.y+b.pos.y)*.5
      tyres[i]={wheel=w,y=y,force=vec3(),normal=0,traction=0,drag=0,shear=0}
      n,mid=n+1,mid+y
    end
  end
  if n==0 then return end
  mid,cy=mid/n,cy/mass
  local spread,total=0,0
  for _,t in pairs(tyres) do spread=spread+(t.y-mid)^2 end
  for _,t in pairs(tyres) do
    t.share=min(1.7,max(.3,1+n*(cy-mid)*(t.y-mid)/max(.01,spread)))
    total=total+t.share
  end
  for _,t in pairs(tyres) do t.load=mass*9.81*t.share/total end
end

local function eligible(t,w)
  return t and w and w==t.wheel and not w.isBroken and not w.isTireDeflated
    and finite(w.wheelSpeed) and w.coreData~=nil
end
function M.probe(i,w)
  return eligible(tyres[i],w)
end

-- Use the actual steered hub axis and orient its tangent towards the
-- front of the vehicle. Left and right JBeam axes can have opposite signs.
local function direction(a,b,f)
  local x,y=a.y-b.y,b.x-a.x
  local len=sqrt(x*x+y*y)
  if not (len>.001 and len<4 and abs(a.z-b.z)<len*1.6) then return end
  if x*f.x+y*f.y<0 then len=-len end
  return x/len,y/len
end
function M.describe(i,w,hubA,hubB,forward)
  local t=tyres[i]
  if not eligible(t,w) then return end
  local fx,fy=direction(hubA or obj:getNodePosition(w.node1),hubB or obj:getNodePosition(w.node2),
    forward or obj:getDirectionVector())
  if not fx then return end
  local a,b=obj:getNodeVelocityVector(w.node1),obj:getNodeVelocityVector(w.node2)
  local slip=w.wheelSpeed-.5*(fx*(a.x+b.x)+fy*(a.y+b.y))
  -- Locked or braked tyres skid, but the tread is not digging under power.
  local spin=w.wheelSpeed*slip>0 and min(abs(slip),abs(w.wheelSpeed)) or 0
  return t.load,abs(slip),w.radius,fx,fy,w.wheelSpeed<0 and -spin or spin
end

local function clear(t)
  t.bed,t.normal,t.traction,t.drag,t.shear,t.push=nil,0,0,0,0,0
  t.force:set(0,0,0)
end
function M.receive(beds,mode)
  active,age,elapsed=false,0,1
  for i,t in pairs(tyres) do
    local b=type(beds)=='table' and beds[i]
    if type(b)=='table' and finite(b[1]) and finite(b[2]) and finite(b[3]) and finite(b[4])
      and finite(b[5]) and finite(b[6]) and finite(b[7]) and b[4]>=0 and b[4]<=.53
      and b[5]^2+b[6]^2<.51 and b[7]>=0 and b[7]<=1 and finite(b[8]) and b[8]>=0 and b[8]<=2.15 then
      t.x,t.y,t.bed,t.rr,t.gx,t.gy,t.sink=b[1],b[2],b[3],b[4],b[5],b[6],b[7]
      t.capacity=b[8]
      local tread=min(1,max(0,t.wheel.treadCoef or .55))
      t.mu=mode=='easy' and .50 or (mode=='real' and .32 or .46)*(.70+.55*tread)
      active=true
    else
      clear(t)
    end
  end
end

-- Resample the unsprung pose at 500 Hz, independently of the graphics
-- rate. Read angular speed and apply torque at every physics step.
local function contact(t,w,p,f)
  local a,b=obj:getNodePosition(w.node1),obj:getNodePosition(w.node2)
  local fx,fy=direction(a,b,f)
  if not fx then clear(t) return end
  local dx,dy=p.x+.5*(a.x+b.x)-t.x,p.y+.5*(a.y+b.y)-t.y
  local u,v=obj:getNodeVelocityVector(w.node1),obj:getNodeVelocityVector(w.node2)
  local vx,vy,vz=(u.x+v.x)*.5,(u.y+v.y)*.5,(u.z+v.z)*.5
  local speed=sqrt(vx*vx+vy*vy)
  if dx*dx+dy*dy>min(10,1.1+speed*(age+.12))^2 then clear(t) return end
  local bottom=p.z+.5*(a.z+b.z)-w.radius
  local dz=t.bed+t.gx*dx+t.gy*dy-bottom
  if not finite(dz) or dz>3 or not finite(speed) or not finite(vz) then clear(t) return end
  local travel=.025+.045*w.radius
  local relative=vz-t.gx*vx-t.gy*vy
  -- Unilateral spring and damper, with no suction on rebound. Limit
  -- rebound speed when deep powder is switched on underneath a car.
  local damping=1.38*relative/sqrt(9.81*travel)
  local support=dz>0 and max(0,min(t.capacity,2.15-1.6*max(0,relative),dz/travel-damping)) or 0
  local normal=t.load*support
  -- Crushing the front of a drift costs force even at walking pace.
  -- The momentum imparted to loose snow grows with speed squared.
  local motion=min(1,max(0,(speed-.025)/.85))*min(1,max(0,(dz+.025)/.025))
  local push=t.load/9.81*min(2.35,plough*(2650+38*speed*speed))*motion
  local rolling=t.load*t.rr*motion+push
  t.push=push
  local k=rolling/max(.01,speed)
  t.normal,t.drag,t.fx,t.fy=normal,rolling,fx,fy
  t.rx,t.ry=-vx*k-t.gx*normal,-vy*k-t.gy*normal
  t.long,t.side=vx*fx+vy*fy,vy*fx-vx*fy
end

function M.step(dt)
  if not active or dt<=0 then return end
  ploughAge=ploughAge+dt
  if ploughAge>.215 then target,plough=0,0 end
  plough=plough+(target-plough)*dt/(.045+dt)
  age,elapsed=age+dt,elapsed+dt
  if age>.215 or not (playerInfo and playerInfo.firstPlayerSeated) then
    for _,t in pairs(tyres) do clear(t) end
    active=false
    return
  end
  local p,f
  if elapsed>=.002 then
    elapsed=elapsed%.002
    p,f=obj:getPosition(),obj:getDirectionVector()
  end
  for i,t in pairs(tyres) do
    if t.bed then
      local w=wheels.wheels[i]
      if not eligible(t,w) then clear(t)
      elseif p then contact(t,w,p,f) end
      if t.bed and (t.normal>0 or t.drag>0) then
        -- Combined-slip friction circle. A free wheel cannot supply
        -- thrust: the ground reaction consumes equal wheel torque.
        -- Allow the contact to develop shear stress gradually. A light
        -- free wheel otherwise alternates braking and driving impulses
        -- about zero. Drop the old shear at a change of slip direction.
        local slip=w.wheelSpeed-t.long
        if t.shear*slip<0 then t.shear=0 end
        t.shear=t.shear+(slip-t.shear)*dt/(.008+dt)
        if abs(t.shear)<abs(slip) then slip=t.shear end
        local k=t.mu*t.normal/sqrt(.68^2+slip*slip+t.side*t.side)
        local drive,side=slip*k,-t.side*k
        t.traction=drive
        t.force:set((t.rx+t.fx*drive-t.fy*side)*.5,(t.ry+t.fy*drive+t.fx*side)*.5,t.normal*.5)
        obj:applyForceVector(w.node1,t.force)
        obj:applyForceVector(w.node2,t.force)
        -- BeamNG refreshes propulsionTorque from the drivetrain just
        -- before this hook. Never change the stored powertrain request.
        local core=w.coreData
        core.propulsionTorque=core.propulsionTorque-drive*(w.dynamicRadius or w.radius)*w.wheelDir
      else
        t.traction,t.shear=0,0
      end
    end
  end
end

function M.status()
  local out={}
  for i,t in pairs(tyres) do
    out[i]={load=t.load,normal=t.normal,traction=t.traction,drag=t.drag,push=t.push or 0,sink=t.sink,bed=t.bed}
  end
  return out
end
return M
