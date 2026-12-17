-- Small local-space meshes for the player car. They follow live JBeam nodes.
-- One upload per attachment, no re-tessellation while the snow builds or sheds.
local M = {}
local abs, min, max, sin, cos, sqrt = math.abs, math.min, math.max, math.sin, math.cos, math.sqrt
local GROUP = 'Snowpack3DTransientClumps'
local stations, group, hidden, count, failed = {}, nil, 0, 0, false
local cfg

local coats, sprayClock = nil,0
local waveZ,waveAge,waveGain=-math.huge,1,0
local function part()
  return {verts={}, normals={}, uvs={}, faces={},
    material=scenetree.findObject('snowwx_groundSnow') and 'snowwx_groundSnow' or 'Snowpack3DOutdoorPowder'}
end

local function vertex(p,v,n)
  local i=#p.verts+1
  p.verts[i]={x=v.x,y=v.y,z=v.z}
  p.normals[i]={x=n.x,y=n.y,z=n.z}
  p.uvs[i]={u=(v.x+.43*v.y)*3,v=(v.z-.56*v.y)*3}
  return i
end
local function face(p,i,j,k)
  local t=p.faces
  -- The inside of a curled rim patch can reverse a small triangle.
  local a,b,c=p.verts[i],p.verts[j],p.verts[k]
  local u,v,w=p.normals[i],p.normals[j],p.normals[k]
  local x,y,z=b.x-a.x,b.y-a.y,b.z-a.z
  local dx,dy,dz=c.x-a.x,c.y-a.y,c.z-a.z
  if (y*dz-z*dy)*(u.x+v.x+w.x)+(z*dx-x*dz)*(u.y+v.y+w.y)+(x*dy-y*dx)*(u.z+v.z+w.z)>0 then
    j,k=k,j
  end
  t[#t+1]={v=i-1,n=i-1,u=i-1}
  t[#t+1]={v=j-1,n=j-1,u=j-1}
  t[#t+1]={v=k-1,n=k-1,u=k-1}
end

-- Deterministic per-patch irregularity. The same deposit keeps its outline
-- while the car moves; only its amount changes.
local function wobble(seed,angle,k1,k2,phase)
  return 1+k1*sin(3*angle+seed)+k2*sin(5*angle+.4*seed+phase)
end

-- Irregular, shallow patches with soft edges. Their bases taper into
-- the part underneath. For rims, bend the patch around the wheel axis.
-- `shape` lets a caller vary outline and rim height per deposit so a group
-- of patches never repeats the same silhouette.
local function patch(p,centre,normal,tangent,a,b,height,seed,r,shape)
  local side=normal:cross(tangent)
  local start=vertex(p,centre+normal*height,normal)
  local n=10
  local k1,k2,phase=.18,.12,0
  if shape then k1,k2,phase=shape.k1,shape.k2,shape.phase end
  for ring=1,2 do
    for i=0,n-1 do
      local angle=math.pi*2*i/n
      local f=(ring==1 and .71 or 1)*wobble(seed,angle,k1,k2,phase)
      local x,y=f*a*cos(angle),f*b*sin(angle)
      local z=ring==1 and height*(.56+.25*sin(2*angle+seed)) or -height*.8
      local axis=tangent
      if r then
        local arc=x/r
        local base=r-y
        x,y=sin(arc)*base, r-cos(arc)*base
        axis=tangent*cos(arc)+side*sin(arc)
      end
      local outward=axis*(cos(angle)/a)+normal:cross(axis)*(sin(angle)/b)
      local up=(normal+outward*(ring==1 and height or 4*height)):normalized()
      vertex(p,centre+tangent*x+side*y+normal*z,up)
    end
  end
  for i=1,n do
    local j=i%n+1
    face(p,start,start+j,start+i)
    face(p,start+i,start+j,start+n+i)
    face(p,start+j,start+n+j,start+n+i)
  end
end

local function upload(p)
  if not group then
    group = createObject('SimGroup')
    group:registerObject(GROUP)
    group.canSave = false
    scenetree.MissionGroup:addObject(group.obj or group)
  end
  local o = createObject('ProceduralMesh')
  o:registerObject('')
  o.canSave = false
  o.decalSurface = '0'
  group:addObject(o.obj or o)
  o:setHidden(true)
  o:setField('collisionType',0,'None')
  o:createMesh({{p}})
  return o
end

-- Per-wheel, per-frame pseudo random number. The seed mixes the wheel,
-- the station age and the frame counter, so deposits differ between wheels
-- and between passes but stay stable while a single mesh is being built.
local rngState=0
local function rnd()
  rngState=(rngState*1103515245+12345)%2147483648
  return rngState/2147483648
end
local function reseed(a,b,c)
  rngState=(a*7919+b*104729+c*1299709+12345)%2147483648
end

-- A deposit on the rotating wheel: rims and sidewall only, sized from the
-- real wheel geometry, scattered over the whole face instead of a ring of
-- identical patches at one angle.
local function wheelDeposit(p,s,phase,rimBias)
  local out=vec3(0,1,0)
  local count=14
  for i=0,count-1 do
    reseed(s.id,phase+i,math.floor(i*.7+phase))
    local rim=rnd()<rimBias
    local t=rnd()*math.pi*2
    -- Spread over the face: rims across the disc, sidewall in a band just
    -- inside the tread. Radius fraction keeps every patch on the wheel.
    local rf=rim and math.sqrt(.10+.62*rnd()) or (.74+.20*rnd())
    local radius=rim and s.hub*rf or s.hub+rf*(s.radius-s.hub)
    local y=rim and s.hubWidth*.47*(rnd()*2-1) or s.width*.488*(.86+.14*rnd())
    local f=.72+.28*rnd()
    local width=rim and .17*s.hub*(.6+.7*rnd()) or .16*(s.radius-s.hub)*(.6+.7*rnd())
    local height=(rim and .070 or .075)*s.radius*(.5+.9*rnd())*f
    local shape={k1=.24*rnd()+.06,k2=.19*rnd()+.03,phase=rnd()*6.28}
    patch(p,vec3(radius*sin(t),y,radius*cos(t)),out,vec3(cos(t),0,-sin(t)),
      width*(.9+.5*rnd()),width*.62*f,height,t,radius,shape)
  end
end

-- A deposit on the body behind the wheel: one skirt at the arch plus a
-- scatter of small streaks spread over the panel instead of three equal
-- patches in a row.
local function bodyDeposit(p,s,phase)
  local axis,down=vec3(1,0,0),vec3(0,0,-1)
  local f=min(1,s.width/.19)
  reseed(s.id,math.floor((phase%97)*16),17)
  local shape={k1=.10+.14*rnd(),k2=.06+.10*rnd(),phase=rnd()*6.28}
  patch(p,vec3(0,0,0),down,axis,s.width*.34,.07*f,.05*f,phase,nil,shape)
  local count=5
  for i=1,count do
    reseed(s.id,math.floor((phase%97)*16),i+31)
    local k=(.62+.38*rnd())*f
    local x=(rnd()*2-1)*s.width*.33
    local y=(rnd()*2-1)*.010
    patch(p,vec3(x,y,-.016*k*rnd()),down,axis,
      s.width*(.07+.09*rnd()),.026+.020*rnd()*k,.034+.026*rnd()*k,i+phase,nil,
      {k1=.2*rnd()+.04,k2=.16*rnd()+.02,phase=rnd()*6.28})
  end
end

local function build(s,wheel,phase)
  phase=phase or s.id*2.39996
  local p=part()
  if wheel then wheelDeposit(p,s,phase,.55)
  else bodyDeposit(p,s,phase) end
  return upload(p)
end

local function nodeId(n)
  if type(n)=='table' then return n.cid end
  return type(n)=='number' and n or nil
end

-- Cache axle, rotating spoke and a genuine body node behind this wheel.
-- In JBeam rest space +Y is aft. Skip the body effect on exposed wheels.
local function prepare(s,v,vd)
  local w = vd and vd.wheels and vd.wheels[s.id]
  if not w or not vd.nodes then return false end
  local a,b = nodeId(w.node1),nodeId(w.node2)
  if not (a and b and vd.nodes[a] and vd.nodes[b]) then return false end
  local ax,bx = vec3(vd.nodes[a].pos),vec3(vd.nodes[b].pos)
  local axis = (bx-ax):normalized()
  local centre = (ax+bx)*.5
  local hubWidth = min(.65,max(.07,tonumber(w.hubWidth) or s.width))
  if w.offsetFromNode==1 then centre=ax+axis*(hubWidth*.5)
  elseif w.offsetFromNode==2 then centre=bx-axis*(hubWidth*.5) end
  centre = centre+axis*(tonumber(w.wheelOffset) or 0)
  s.a,s.b,s.offset = a,b,(centre-ax):dot(axis)
  s.out = axis.x*centre.x < 0 and -1 or 1
  s.spoke = nodeId(w.nodes and (w.nodes[1] or w.nodes[0]))
  if not (s.spoke and vd.nodes[s.spoke]) then return false end
  s.width = min(.65,max(.07,tonumber(w.tireWidth) or s.width))
  s.hubWidth = hubWidth
  s.radius = min(1.2,max(.12,tonumber(w.radius) or .34))
  s.hub = min(s.radius*.9,max(.06,tonumber(w.hubRadius) or s.radius*.64))
  local score = .28^2
  s.ground=centre.z-s.radius
  for id,n in pairs(vd.nodes) do
    local p = n.pos
    if p and not n.wheelID and not n.fixed and n.collision~=false and n.staticCollision~=false then
      local rear = p.y-centre.y-s.radius
      if rear>0 and rear<.34 and p.z<centre.z+.04 and p.z>s.ground+.075
          and abs(p.x-centre.x)<s.width*.48 then
        local d = (rear-.075)^2 + (p.x-centre.x)^2 + (p.z-centre.z+s.radius*.38)^2
        if d<score then
          s.anchor,score = n.cid or id,d
          s.inward=vec3((centre.x-p.x)*.85,0,0)
        end
      end
    end
  end
  return true
end

local function show(t,visible)
  if t.obj and t.visible~=visible then
    t.obj:setHidden(not visible)
    t.visible = visible
  end
end

local function move(t,p,q)
  t.obj:setPosRot(p.x,p.y,p.z,q.x,q.y,q.z,q.w)
  show(t,true)
end

local function draw(s,v,pos,orient,canBuild)
  local w,b = s.wheel,s.body
  if w.amount<.04 then show(w,false)
  elseif w.obj or canBuild then
    local a = vec3(v:getNodePosition(s.a))
    local axis = (vec3(v:getNodePosition(s.b))-a):normalized()
    local mid = a+axis*s.offset
    local radial = (vec3(v:getNodePosition(s.spoke))-mid):projectToOriginPlane(axis)
    local r2 = radial:squaredLength()
    if r2<.001 or r2>s.radius*s.radius*1.6 then
      show(w,false)
    else
      if not w.obj then w.obj,canBuild = build(s,true),false end
      axis = axis*s.out
      -- Grow out of the sidewall rather than scaling the whole wheel.
      move(w,pos+mid-axis*((1-w.amount)*.059*s.radius),quatFromDir(axis,radial:normalized()))
    end
  end
  if b.amount<.04 then show(b,false)
  elseif b.obj or canBuild then
    if not b.obj then b.obj,canBuild = build(s,false),false end
    local size = .22+.78*b.amount
    if not b.scale or abs(b.scale-size)>.025 then
      b.obj:setScale(vec3(size,size,size))
      b.scale = size
    end
    move(b,pos+vec3(v:getNodePosition(s.anchor))+orient*s.inward,orient)
  end
  return canBuild
end

-- Extra snow on a low nose, bonnet and the lower lip of the windscreen.
-- Use the vehicle's collision triangles so missing panels stay bare. Each
-- panel is a separate mesh. Hide it on deformation or an opened bonnet.
local function panel(name)
  if type(name)~='string' then return end
  local n=name:lower()
  if n:find('windshield',1,true) or n:find('windscreen',1,true) then return 'glass' end
  if n:find('hood',1,true) or n:find('bonnet',1,true) then return 'hood' end
  if n:find('bumper',1,true) or n:find('fascia',1,true) or n:find('splitter',1,true) then return 'nose' end
end
local function identify(t)
  local kind=panel(t.group) or panel(t.partOrigin)
  if kind then return kind end
  if type(t.group)=='table' then
    for _,g in pairs(t.group) do
      kind=panel(g)
      if kind then return kind end
    end
  end
end
local function panels(vd,s)
  local sets={}
  if not (vd.nodes and vd.triangles) then return sets end
  local front=math.huge
  for _,w in pairs(vd.wheels) do
    local node=vd.nodes[nodeId(w.node1)]
    if node and node.pos then front=min(front,node.pos.y) end
  end
  if front==math.huge then return sets end
  for _,tri in pairs(vd.triangles) do
    local a,b,c=vd.nodes[tri.id1],vd.nodes[tri.id2],vd.nodes[tri.id3]
    if a and b and c and a.pos and b.pos and c.pos and not (a.wheelID or b.wheelID or c.wheelID) then
      local kind=identify(tri)
      if not kind and a.pos.y<front and b.pos.y<front and c.pos.y<front then
        kind='nose'
      end
      if kind then
        local p,q,r=vec3(a.pos),vec3(b.pos),vec3(c.pos)
        local centre=(p+q+r)/3
        local edge=(q-p):cross(r-p)
        local area=edge:length()*.5
        local n=edge:normalized()
        if kind=='nose' and n.y>0 or kind~='nose' and n.z<0 then n=-n end
        if area>.003 and area<2.2 and
          ((kind=='nose' and centre.y<front+.23 and n.y<-.62 and centre.z<s.ground+.90)
          or (kind=='glass' and n.z>.15 and n.y<-.12)
          or (kind=='hood' and n.z>.68 and centre.y<front+1.65)) then
          local set=sets[kind]
          if not set then
            set={kind=kind,anchor=tri.id1,base=p,amount=0,
              axis=kind=='glass' and vec3(0,-.7,.7) or kind=='hood' and vec3(0,0,1) or vec3(0,-1,0),
              bottom=math.huge}
            sets[kind]=set
          end
          set[#set+1]={a=p,b=q,c=r,area=area,n=n}
          set.bottom=min(set.bottom,p.z,q.z,r.z)
          if not set.other or (q-set.base):squaredLength()>set.range then
            set.other,set.delta,set.range=tri.id2,q-set.base,(q-set.base):squaredLength()
          end
        end
      end
    end
  end
  return sets
end

local function buildPanel(set)
  local p,qty=part(),0
  local glass,nose=set.kind=='glass',set.kind=='nose'
  local limit=glass and 12 or nose and 34 or 26
  local function fract(x) return x-math.floor(x) end
  for i,t in ipairs(set) do
    local tangent=vec3(1,0,0):projectToOriginPlane(t.n):normalized()
    for j=1,math.ceil(t.area*(glass and 48 or 24)) do
      local seed=i*7.33+j*2.88
      local u,v=fract(seed*.732),fract(seed*.312)
      if u+v>1 then u,v=1-u,1-v end
      local pt=t.a+(t.b-t.a)*u+(t.c-t.a)*v
      -- Leave the sight line open. No deposits above the wiper line.
      if not glass or pt.z-set.bottom<.075 then
        local k=.68+.3*sin(seed*2.73)
        local a=(glass and .085 or nose and .24 or .15)*k
        local b=(glass and .035 or .102)*k
        local height=(glass and .026 or nose and .072 or .043)*k
        patch(p,pt-set.base,t.n,tangent,a,b,height,seed)
        qty=qty+1
      end
      if qty>=limit then break end
    end
    if qty>=limit then break end
  end
  if qty==0 then set.empty=true return end
  return upload(p)
end

local function updatePanels(v,pos,near,canBuild,orient,speed,dt,c,storm,top,plunge)
  for kind,set in pairs(coats) do
    local skin=kind=='nose' and .072 or kind=='hood' and .043 or .026
    local buried=min(1,max(0,(top-set.bottom+.04)*5))
    if waveAge<.16 and waveGain>0 then
      local bottom=pos.z+v:getNodePosition(set.anchor).z+set.bottom-set.base.z
      buried=max(buried,min(1,max(0,(waveZ-bottom+.04)*5)))
    end
    local impact=kind=='nose' and plunge or plunge*buried
    local gain=.018*storm+.13*impact
    local shed=.000045*speed*speed+(c.bodyMelt~=false and .002*(c.bodyMeltSpeed or 1) or 0)
    if speed>15 and kind~='nose' then shed=shed*1.6 end
    set.amount=c.bodySnow and min(1,max(0,set.amount+dt*(gain*(c.bodyBuildSpeed or 1)-shed))) or 0
    if not near or set.empty or set.amount<.08 then
      show(set,false)
    elseif set.obj or canBuild then
      if not set.obj then set.obj,canBuild=buildPanel(set),false end
      if set.obj then
        if not orient then orient=quatFromDir(-vec3(v:getDirectionVector()),vec3(v:getDirectionVectorUp())) end
        local root=vec3(v:getNodePosition(set.anchor))
        local delta=vec3(v:getNodePosition(set.other))-root
        if (delta-orient*set.delta):squaredLength()>.14^2 or root:squaredLength()>400 then show(set,false)
        else
          -- A soft lip slips forward down the bonnet as the snow sheds.
          local slide=kind=='hood' and vec3(0,-.045*(1-set.amount),0) or vec3()
          move(set,pos+root+orient*(slide-set.axis*(skin*(.78-set.amount))),orient)
        end
      end
    end
  end
end

-- Measure the advancing wave before a low bumper opens a path for the
-- tyres. No extra ray casts. A raised plough should not coat the cabin.
function M.sweep(packet,heights)
  if failed or not next(heights) then return end
  local vx,vy=tonumber(packet.vx) or 0,tonumber(packet.vy) or 0
  local speed=vx*(tonumber(packet.fx) or 0)+vy*(tonumber(packet.fy) or 0)
  if not (speed>=.4 and speed<500) then return end
  local peak,gain=-math.huge,0
  for i=1,#packet,4 do
    local id=packet[i]
    local h=heights[id]
    if h and id>=0 and h>packet[i+3]+.025 then
      peak=max(peak,h)
      gain=max(gain,min(12,speed)*min(1,(h-packet[i+3])*3))
    end
  end
  waveZ,waveAge,waveGain=peak+min(.22,.0012*speed*speed),0,gain
end

function M.contact(id,x,y,h,width,slip,depth,fresh)
  if failed or id<0 or id>=8 or depth<=0 then return end
  local s = stations[id]
  if not s then
    s = {id=id,width=width,wheel={amount=0},body={amount=0}}
    stations[id] = s
  end
  s.age,s.slip,s.powder = 0,min(25,abs(slip)),min(1,depth/.14)*(.2+.8*fresh)
  s.height=depth*(.08+.92*fresh)
end

local function tick(v,dt)
  if hidden>0 then hidden=hidden-1 end
  if not next(stations) then return end
  if not cfg then cfg=require('snowWeather/settings') end
  local c=cfg.values
  if not c or not (c.tyreSnow or c.bodySnow) then
    if group then M.reset() end
    stations = {}
    return
  end
  dt = min(.25,max(0,dt))
  local velocity=vec3(v:getVelocity())
  local speed = min(90,velocity:length())
  local pos = vec3(v:getPosition())
  local near = hidden==0 and (not getCameraPosition or (vec3(getCameraPosition())-pos):squaredLength()<55^2)
  local orient,vd,canBuild = nil,nil,true
  local top,plunge=-math.huge,waveAge<.16 and waveGain or 0
  waveAge=waveAge+dt
  local storm=c.snowfall and min(1,max(0,c.intensity or 0)) or 0
  local spray,sideways
  sprayClock=sprayClock+dt
  count = 0
  for _,s in pairs(stations) do
    local slip = s.age<.09 and s.slip or 0
    local gain = s.age<.09 and speed+slip>.3 and min(12,speed+.5*slip)*s.powder or 0
    s.age = s.age+dt
    if s.ready==nil and (gain>0 or storm>0) then
      if not vd then
        local data=core_vehicle_manager and core_vehicle_manager.getVehicleData(v:getID())
        vd=data and data.vdata or {}
      end
      s.ready=prepare(s,v,vd)
      if s.ready and not coats then coats=panels(vd,s) end
    end
    if s.ready then
      local w,b = s.wheel,s.body
      if s.age<=dt+.09 then
        top=max(top,s.ground+s.height)
        plunge=max(plunge,gain*min(1,s.height/.45))
      end
      -- Also feed the parent's conforming body grime pass where present,
      -- including mesh roads that never report SNOW to the tread nodes.
      if c.bodySnow and gain>0 then
        s.spray=(s.spray or 0)+dt*gain*min(8,s.height*13+storm)*(c.bodyBuildSpeed or 1)
      elseif not c.bodySnow then s.spray=0
      end
      if sprayClock>=.45 and s.spray and s.spray>.1 then
        if not spray then
          spray={}
          local left=vec3(v:getDirectionVectorUp()):cross(vec3(v:getDirectionVector()))
          sideways=max(-1,min(1,left:dot(velocity)/max(speed,2)))
        end
        local i=#spray
        spray[i+1],spray[i+2],spray[i+3]=s.id,min(80,s.spray),1
        spray[i+4],spray[i+5],spray[i+6],spray[i+7]=0,sideways,speed,0
        s.spray=0
      end
      local shed = .005 + .00018*speed*speed + .002*slip*slip
      local melt = c.bodyMelt~=false and .002*(c.bodyMeltSpeed or 1) or 0
      w.amount = c.tyreSnow and min(1,max(0,w.amount+dt*(gain*.067*(c.tyreBuildSpeed or 1)-shed))) or 0
      b.amount = c.bodySnow and s.anchor and min(1,max(0,b.amount+dt*(gain*.024*(c.bodyBuildSpeed or 1)-melt-.000025*speed*speed))) or 0
      if near and (w.amount>=.04 or b.amount>=.04) then
        if b.amount>=.04 and not orient then orient=quatFromDir(-vec3(v:getDirectionVector()),vec3(v:getDirectionVectorUp())) end
        canBuild=draw(s,v,pos,orient,canBuild)
        if w.visible or b.visible then count=count+1 end
      else
        show(w,false)
        show(b,false)
      end
    end
  end
  if sprayClock>=.45 then
    sprayClock=0
    if c.bodySnow and spray and snowWeather_core and snowWeather_core.bodySpray then
      pcall(snowWeather_core.bodySpray,v:getID(),spray)
    end
  end
  if coats then
    -- Sheltered and dry contacts should not accumulate a fresh layer.
    if top==-math.huge then storm=0 end
    updatePanels(v,pos,near,canBuild,orient,speed,dt,c,storm,top,plunge)
  end
end

function M.reset()
  coats,sprayClock=nil,0
  waveZ,waveAge,waveGain=-math.huge,1,0
  stations,group,hidden,count,failed = {},nil,0,0,false
  local old = scenetree and scenetree.findObject and scenetree.findObject(GROUP)
  if old then old:delete() end
end

function M.beforeCollision()
  hidden,count = 2,0
  if coats then for _,set in pairs(coats) do show(set,false) end end
  for _,s in pairs(stations) do
    show(s.wheel,false)
    show(s.body,false)
  end
end

function M.update(v,dt)
  if failed then return end
  local ok,err = pcall(tick,v,dt)
  if not ok then
    pcall(M.reset)
    failed = true
    if log then log('W','snowpackClumps',tostring(err)) end
  end
end

function M.count() return count end
return M
