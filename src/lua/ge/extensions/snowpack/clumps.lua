-- Small local-space meshes for the player car. They follow live JBeam nodes.
-- One upload per attachment, no re-tessellation while the snow builds or sheds.
local M = {}
local abs, min, max, sin, cos, sqrt = math.abs, math.min, math.max, math.sin, math.cos, math.sqrt
local GROUP = 'Snowpack3DTransientClumps'
local stations, group, hidden, count, failed = {}, nil, 0, 0, false
local cfg

-- Two slightly irregular rings plus the poles. BeamNG expects clockwise faces.
local function lump(p, x,y,z, a,b,c, angle,seed)
  local sa,ca = sin(angle),cos(angle)
  local first = #p.verts
  local function vertex(i,j,k)
    local f = 1 + .11*sin(seed+#p.verts*3.79)
    local u,v,w = a*i*f,b*j*f,c*k*f
    local nx,ny,nz = i/a,j/b,k/c
    local inv = 1/sqrt(nx*nx+ny*ny+nz*nz)
    local n = #p.verts+1
    p.verts[n] = {x=x+ca*u+sa*w, y=y+v, z=z-sa*u+ca*w}
    p.normals[n] = {x=(ca*nx+sa*nz)*inv, y=ny*inv, z=(-sa*nx+ca*nz)*inv}
    p.uvs[n] = {u=(x+u+.4*v)*3, v=(z+w-.5*v)*3}
  end
  vertex(0,0,-1)
  for j=-1,1,2 do
    for i=0,5 do
      local t = i*math.pi/3 + seed
      vertex(.866*cos(t),.866*sin(t),j*.5)
    end
  end
  vertex(0,0,1)
  local function face(i)
    local id = first+i
    p.faces[#p.faces+1] = {v=id,n=id,u=id}
  end
  for i=1,6 do
    local j = i%6+1
    face(0) face(i) face(j)
    face(i) face(i+6) face(j)
    face(j) face(i+6) face(j+6)
    face(13) face(j+6) face(i+6)
  end
end

local function build(s,wheel)
  if not group then
    group = createObject('SimGroup')
    group:registerObject(GROUP)
    group.canSave = false
    scenetree.MissionGroup:addObject(group.obj or group)
  end
  local p = {verts={}, normals={}, uvs={}, faces={},
    material=scenetree.findObject('snowwx_groundSnow') and 'snowwx_groundSnow' or 'Snowpack3DOutdoorPowder'}
  local phase = s.id*2.39996
  if wheel then
    -- +Y points outboard. Pairs of overlapping lobes hug the rim lip and
    -- the tyre shoulder, leaving gaps between the deposits and the spokes.
    for i=0,4 do
      local t = phase + 1.257*i + .29*sin(i*7.7+phase)
      local f = s.radius*(.82+.24*sin(t*4.3))
      for j=0,1 do
        local r = j==0 and s.hub or s.hub+.62*(s.radius-s.hub)
        local y = j==0 and s.hubWidth*.49 or s.width*.49
        local a = t+j*.19
        lump(p,sin(a)*r,y,cos(a)*r, f*(.24-.08*j), .066*f, f*(.108-.033*j), a,t+j)
      end
    end
  else
    -- A rough fringe along the bottom of the sill or rear bumper.
    for i=-2,2 do
      local f = .81+.22*sin(i*4.81+phase)
      lump(p,i*s.width*.154, .008*sin(i+phase), -.028*f,
        s.width*.18,.05*f,.065*f,.17*sin(i+phase),phase+i)
    end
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
  local score = .35^2
  local x = centre.x + (centre.x<0 and -1 or 1)*.25*s.width
  for id,n in pairs(vd.nodes) do
    local p = n.pos
    if p and not n.wheelID and not n.fixed and n.collision~=false and n.staticCollision~=false then
      local rear = p.y-centre.y-s.radius
      if rear>0 and rear<.42 and p.z<centre.z+.08 and p.z>centre.z-s.radius then
        local d = (rear-.075)^2 + (p.x-x)^2 + (p.z-centre.z+s.radius*.38)^2
        if d<score then s.anchor,score = n.cid or id,d end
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
    move(b,pos+vec3(v:getNodePosition(s.anchor)),orient)
  end
  return canBuild
end

function M.contact(id,x,y,h,width,slip,depth,fresh)
  if failed or id<0 or id>=8 or depth<=0 then return end
  local s = stations[id]
  if not s then
    s = {id=id,width=width,wheel={amount=0},body={amount=0}}
    stations[id] = s
  end
  s.age,s.slip,s.powder = 0,min(25,abs(slip)),min(1,depth/.14)*(.2+.8*fresh)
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
  local speed = min(90,vec3(v:getVelocity()):length())
  local pos = vec3(v:getPosition())
  local near = hidden==0 and (not getCameraPosition or (vec3(getCameraPosition())-pos):squaredLength()<55^2)
  local orient,vd,canBuild = nil,nil,true
  count = 0
  for _,s in pairs(stations) do
    local slip = s.age<.09 and s.slip or 0
    local gain = s.age<.09 and speed+slip>.3 and min(12,speed+.5*slip)*s.powder or 0
    s.age = s.age+dt
    if s.ready==nil and gain>0 then
      if not vd then
        local data=core_vehicle_manager and core_vehicle_manager.getVehicleData(v:getID())
        vd=data and data.vdata or {}
      end
      s.ready=prepare(s,v,vd)
    end
    if s.ready then
      local w,b = s.wheel,s.body
      local shed = .005 + .00018*speed*speed + .002*slip*slip
      local melt = c.bodyMelt~=false and .002*(c.bodyMeltSpeed or 1) or 0
      w.amount = c.tyreSnow and min(1,max(0,w.amount+dt*(gain*.067*(c.tyreBuildSpeed or 1)-shed))) or 0
      b.amount = c.bodySnow and s.anchor and min(1,max(0,b.amount+dt*(gain*.024*(c.bodyBuildSpeed or 1)-melt-.000025*speed*speed))) or 0
      if near and (w.amount>=.04 or b.amount>=.04) then
        if b.amount>=.04 and not orient then orient=quatFromDir(vec3(v:getDirectionVector()),vec3(v:getDirectionVectorUp())) end
        canBuild=draw(s,v,pos,orient,canBuild)
        if w.visible or b.visible then count=count+1 end
      else
        show(w,false)
        show(b,false)
      end
    end
  end
end

function M.reset()
  stations,group,hidden,count,failed = {},nil,0,0,false
  local old = scenetree and scenetree.findObject and scenetree.findObject(GROUP)
  if old then old:delete() end
end

function M.beforeCollision()
  hidden,count = 2,0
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
