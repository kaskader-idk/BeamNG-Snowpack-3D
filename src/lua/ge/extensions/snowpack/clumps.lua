-- Small local-space meshes for the player car. They follow live JBeam nodes.
-- One upload per attachment, no re-tessellation while the snow builds or sheds.
local M = {}
local abs, min, max, sin, cos, sqrt = math.abs, math.min, math.max, math.sin, math.cos, math.sqrt
local GROUP = 'Snowpack3DTransientClumps'
local stations, group, hidden, count, failed = {}, nil, 0, 0, false
local cfg

local coats, sprayClock = nil,0
local lastVelocity,inertia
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

-- Local, reproducible sequence per attachment. All integer products stay
-- within double precision. Rebuilding the same wheel preserves its pattern.
local rngState=0
local function rnd()
  rngState=(rngState*48271)%2147483647
  return rngState/2147483647
end
local function reseed(a,b,c)
  rngState=1+math.floor(a*7919+b*104729+c*1299709+12345)%2147483646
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
    -- Keep rim patches on the exposed side of the wheel.
    local y=(rim and s.hubWidth*.47 or s.width*.488)*(.86+.14*rnd())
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
  -- Loose-snow equivalents in m³. Only the recesses, rim and arch
  -- carry powder, not the whole volume enclosed by the wheel.
  s.wheel.capacity=.015*s.radius*s.radius*s.width
  s.body.capacity=.004*s.width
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
  if n:find('grill',1,true) then return 'grille' end
  if n:find('roof',1,true) and not n:find('rack',1,true) and not n:find('rail',1,true) then return 'roof' end
  if n:find('bumper',1,true) or n:find('fascia',1,true) or n:find('splitter',1,true) then return 'nose' end
end
local function identify(t)
  local kind=panel(t.group) or panel(t.partOrigin)
  if kind then return kind end
  if type(t.group)=='table' then
    for k,g in pairs(t.group) do
      kind=panel(g) or panel(k)
      if kind then return kind end
    end
  end
end
-- The two interfaces are in rest coordinates. Require overlapping
-- widths and a short gap to a lower panel, never a jump across a cabin.
local function link(from,to)
  if not (from and to) then return end
  local overlap=min(from.right,to.right)-max(from.left,to.left)
  if overlap<.18 or abs(from.front-to.back)>.48 or from.bottom-to.top>.52
      or to.bottom>from.bottom+.025 then return end
  from.target=to
  from.gap=vec3(0,to.back-from.front,min(-.015,to.top-from.bottom))
  from.flight=.08+sqrt(-2*from.gap.z/9.81)
end
local function panels(vd)
  local sets={}
  if not (vd.nodes and vd.triangles and vd.wheels) then return sets end
  local front,back,ground=math.huge,-math.huge,0
  for _,w in pairs(vd.wheels) do
    local node=vd.nodes[nodeId(w.node1)]
    if node and node.pos then back=max(back,node.pos.y) end
    if node and node.pos and node.pos.y<front then
      front,ground=node.pos.y,node.pos.z-(tonumber(w.radius) or .34)
    end
  end
  if front==math.huge then return sets end
  for _,tri in pairs(vd.triangles) do
    local a,b,c=vd.nodes[tri.id1],vd.nodes[tri.id2],vd.nodes[tri.id3]
    if a and b and c and a.pos and b.pos and c.pos and not (a.wheelID or b.wheelID or c.wheelID) then
      local kind=identify(tri)
      -- Some cars group the roof with all other bodywork. Restrict
      -- unnamed candidates to high panels between the two axles.
      if not kind and math.min(a.pos.z,b.pos.z,c.pos.z)>ground+1.05 then
        local y=(a.pos.y+b.pos.y+c.pos.y)/3
        if y>=front and y<=back then kind='roof' end
      end
      if not kind and a.pos.y<front and b.pos.y<front and c.pos.y<front then
        kind='nose'
      end
      if kind then
        local p,q,r=vec3(a.pos),vec3(b.pos),vec3(c.pos)
        local centre=(p+q+r)/3
        local edge=(q-p):cross(r-p)
        local area=edge:length()*.5
        local n=edge:normalized()
        local face=kind=='nose' or kind=='grille'
        if face and n.y>0 or not face and n.z<0 then n=-n end
        if area>.003 and area<2.2 and
          ((face and centre.y<front+.23 and n.y<-.62 and centre.z<ground+(kind=='grille' and 1.65 or .90))
          or (kind=='glass' and n.z>.15 and n.y<-.12)
          or (kind=='roof' and n.z>.88 and centre.z>ground+.9)
          or (kind=='hood' and n.z>.68 and centre.y<front+1.65)) then
          local set=sets[kind]
          if not set then
            set={kind=kind,anchor=tri.id1,base=p,amount=0,shift=0,falling=0,
              axis=kind=='glass' and vec3(0,-.7,.7) or face and vec3(0,-1,0) or vec3(0,0,1),
              bottom=math.huge,top=-math.huge,front=math.huge,back=-math.huge,
              left=math.huge,right=-math.huge,area=0,normal=vec3(),
              skin=kind=='nose' and .072 or kind=='hood' and .043 or kind=='grille' and .034 or .026}
            sets[kind]=set
          end
          set[#set+1]={a=p,b=q,c=r,area=area,n=n,source=tri}
          set.area=set.area+area
          set.normal=set.normal+n*area
          set.bottom=min(set.bottom,p.z,q.z,r.z)
          set.top=max(set.top,p.z,q.z,r.z)
          set.front=min(set.front,p.y,q.y,r.y)
          set.back=max(set.back,p.y,q.y,r.y)
          set.left=min(set.left,p.x,q.x,r.x)
          set.right=max(set.right,p.x,q.x,r.x)
          -- A third anchor detects a hinge turning around the first two.
          local arm=(r-set.base):cross(q-set.base):squaredLength()
          if arm>(set.arm or 0) then
            set.arm,set.third,set.across=arm,tri.id3,r-set.base
            set.other,set.delta=tri.id2,q-set.base
          end
        end
      end
    end
  end
  for kind,set in pairs(sets) do
    -- Only a small strip of the glass is allowed to hold snow.
    set.capacity=set.skin*(kind=='glass' and min(set.area,.075*(set.right-set.left)) or set.area)
    set.down=vec3(0,-set.normal.z,set.normal.y):normalized()
    set.lip=vec3(.5*(set.left+set.right),set.front,set.bottom)-set.base
    set.height=max(.03,set.bottom-ground)
    set.outward=set.normal:normalized()
  end
  link(sets.roof,sets.glass)
  link(sets.glass,sets.hood)
  link(sets.hood,sets.grille)
  link(sets.grille,sets.nose)
  if sets.hood and not sets.hood.target then link(sets.hood,sets.nose) end
  return sets
end

-- One continuous cap per panel. Adjacent JBeam triangles share their
-- edge samples, including midpoints. Lower only the perimeter into the
-- paint. The existing panel transform exposes the ridges before the valleys.
local function blanket(set)
  local p,points,ids,edges,tris=part(),{},{},{},{}
  local function point(v)
    points[#points+1]={v=v,n=vec3()}
    return #points
  end
  local function corner(id,v)
    ids[id]=ids[id] or point(v)
    return ids[id]
  end
  local function midpoint(i,j)
    if i>j then i,j=j,i end
    local row=edges[i] or {}
    edges[i]=row
    if not row[j] then row[j]=point((points[i].v+points[j].v)*.5) end
    return row[j]
  end
  local border={}
  local function side(i,j)
    if i>j then i,j=j,i end
    local row=border[i] or {}
    border[i]=row
    row[j]=(row[j] or 0)+1
  end
  local function split(i,j,k,n,depth)
    if depth>0 then
      local a,b,c=midpoint(i,j),midpoint(j,k),midpoint(k,i)
      split(i,a,c,n,depth-1)
      split(a,j,b,n,depth-1)
      split(c,b,k,n,depth-1)
      split(a,b,c,n,depth-1)
      return
    end
    side(i,j) side(j,k) side(k,i)
    points[i].n=points[i].n+n
    points[j].n=points[j].n+n
    points[k].n=points[k].n+n
    tris[#tris+1]={i,j,k}
  end
  -- Same subdivision level throughout a panel avoids T junctions.
  local depth,budget=0,#set
  while depth<4 and budget*4<=1024 do
    depth,budget=depth+1,budget*4
  end
  for _,t in ipairs(set) do
    local s=t.source
    split(corner(s.id1,t.a),corner(s.id2,t.b),corner(s.id3,t.c),t.n,depth)
  end
  for i,row in pairs(border) do
    for j,count in pairs(row) do
      if count==1 then points[i].rim,points[j].rim=true,true end
    end
  end
  for _,q in ipairs(points) do
    local x,y=q.v.x,q.v.y
    local drift=.12*sin(17*x+13*y)+.10*cos(26*y-8*x)+.07*sin(39*x-32*y)
    local height=q.rim and -.65 or .79+drift
    vertex(p,q.v-set.base+set.axis*(height*set.skin),q.n:normalized())
  end
  for _,t in ipairs(tris) do face(p,t[1],t[2],t[3]) end
  return upload(p)
end

local function buildPanel(set)
  if set.kind=='roof' or set.kind=='hood' then return blanket(set) end
  local p,qty=part(),0
  local glass,nose=set.kind=='glass',set.kind=='nose'
  local grille=set.kind=='grille'
  local limit=glass and 12 or nose and 34 or grille and 18 or 26
  local density=glass and 48 or grille and 65 or 24
  local requested,area=0,0
  -- The glass has a separate wiper-line mask. On solid panels share a
  -- limited budget by area so early triangles cannot crowd out later ones.
  if not glass then
    for _,t in ipairs(set) do requested=requested+math.ceil(t.area*density) end
  end
  local function fract(x) return x-math.floor(x) end
  for i,t in ipairs(set) do
    local count=math.ceil(t.area*density)
    if requested>limit then
      area=area+t.area
      count=math.floor(limit*area/set.area+.5)-qty
    end
    local tangent=vec3(1,0,0):projectToOriginPlane(t.n):normalized()
    for j=1,count do
      local seed=i*7.33+j*2.88
      local u,v=fract(seed*.732),fract(seed*.312)
      if u+v>1 then u,v=1-u,1-v end
      local pt=t.a+(t.b-t.a)*u+(t.c-t.a)*v
      -- Leave the sight line open. No deposits above the wiper line.
      if not glass or pt.z-set.bottom<.075 then
        reseed(i,j,limit)
        local k=.37+.63*rnd()
        local a=(glass and .085 or nose and .24 or grille and .10 or .15)*k
        local b=(glass and .035 or grille and .052 or .102)*k*(.66+.48*rnd())
        local height=set.skin*(.45+.55*k)
        patch(p,pt-set.base,t.n,tangent,a,b,height,seed,nil,
          {k1=.06+.22*rnd(),k2=.04+.16*rnd(),phase=6.28*rnd()})
        qty=qty+1
      end
      if qty>=limit then break end
    end
    if qty>=limit then break end
  end
  if qty==0 then set.empty=true return end
  return upload(p)
end

local function anchorPanel(set,v,orient)
  local root=vec3(v:getNodePosition(set.anchor))
  if root:squaredLength()>400 then return end
  local delta=vec3(v:getNodePosition(set.other))-root
  if (delta-orient*set.delta):squaredLength()>.14^2 then return end
  local across=vec3(v:getNodePosition(set.third))-root
  if (across-orient*set.across):squaredLength()>.14^2 then return end
  return root
end

-- One ballistic packet in flight per attachment. Small losses coalesce
-- before launch so spinning wheels do not cause ground queries every frame.
-- The packet keeps the release position and velocity even as the car turns.
local function release(t,volume)
  if volume>0 then t.loose=(t.loose or 0)+volume end
end
local function launch(t,dt,land)
  if not land then t.air,t.loose=nil,nil return false end
  if dt<=0 then return false end
  local a=t.air
  if a then
    a.time=a.time-dt
    if a.time>0 then return false end
    t.air=nil
    land(a.x,a.y,a.z,a.volume)
  end
  return t.loose and (t.loose>=.00005 or t.amount==0)
end
local function drop(t,from,v,height,carry)
  local vz=max(-8,min(8,v.z*carry))
  local time=min(.7,(vz+sqrt(vz*vz+19.62*height))/9.81)
  local k=time*carry
  t.air={x=from.x+k*v.x,y=from.y+k*v.y,z=from.z,time=time,volume=t.loose}
  t.loose=nil
end
-- Only solid snow can be shed. Melt exits the simulation as water.
local function erode(t,gain,shed,melt,dt)
  local before=max(0,t.amount+dt*(gain-melt))
  local lost=min(before,shed*dt)
  t.amount=min(1,before-lost)
  release(t,lost*t.capacity)
end

-- A film flows toward the leading edge. Once it crosses the lip it
-- drains into the lower panel over a short free-fall time. Both reservoirs
-- use the same volume scale. Excess or unsupported snow falls off the car.
local function slide(set,force,gravity,dt,wet,wind)
  if not set or not set.root or dt<=0 then return end
  local glass=set.kind=='glass'
  local grip=(glass and 4.5 or set.kind=='grille' and 8.6 or 1.35)*(1-.55*wet)
  local drive=max(0,force:dot(set.down)-grip-wind)
  local mobile=max(0,set.amount-.17*(1-wet))
  local leaving=mobile*(1-math.exp(-.32*drive*dt))
  set.shift=min(glass and .028 or .083,set.shift+leaving*.26)
  set.amount=set.amount-leaving
  local target=set.target
  if not target or not target.root or target.empty or gravity:dot(set.gap)<-.03 then
    release(set,set.falling+leaving*set.capacity)
    set.falling=0
    return
  end
  local arrived=set.falling*(1-math.exp(-dt/set.flight))
  set.falling=set.falling-arrived+leaving*set.capacity
  if arrived>0 then
    local amount=target.amount+arrived/target.capacity
    release(target,(amount-1)*target.capacity)
    target.shift=target.shift*target.amount/amount
    target.amount=min(1,amount)
  end
end

-- Only static occlusion counts. A parked vehicle still receives snow
-- outdoors, and the exposed bumper can protrude past a garage door.
local sky
local function catchRate(set,orient,velocity,dt)
  if castRayStatic then
    set.skyTime=(set.skyTime or 0)-dt
    local p=set.origin
    if set.skyTime<=0 or (set.sample-p):squaredLength()>.9^2 then
      sky=sky or vec3(0,0,1)
      local d=castRayStatic(p+sky*.12,sky,18)
      set.sheltered=d and d>=0 and d<18
      set.skyTime,set.sample=.24,p
    end
    if set.sheltered then return 0 end
  end
  local n=orient*set.outward
  return min(1,max(0,.26+.74*n.z-.04*min(0,n:dot(velocity))))
end

local function updatePanels(v,pos,near,canBuild,orient,velocity,speed,dt,c,storm,top,plunge,land,exposed)
  if not next(coats) then return end
  if not c.bodySnow then
    lastVelocity,inertia=nil,nil
    for _,set in pairs(coats) do
      set.amount,set.shift,set.falling=0,0,0
      set.loose,set.air=nil,nil
      show(set,false)
    end
    return
  end
  if not orient then orient=quatFromDir(-vec3(v:getDirectionVector()),vec3(v:getDirectionVectorUp())) end
  if not inertia then inertia=vec3() end
  if dt>0 then
    -- Smooth braking impulses over simulation time. Reject teleports.
    local a=lastVelocity and (lastVelocity-velocity)/dt or vec3()
    if a:squaredLength()>45^2 then a=vec3() end
    inertia=inertia+(a-inertia)*(1-math.exp(-dt*12))
    lastVelocity=velocity
  end
  local melt=c.bodyMelt~=false and (c.bodyMeltSpeed or 1) or 0
  for kind,set in pairs(coats) do
    set.root=anchorPanel(set,v,orient)
    if set.root then
      set.origin=pos+set.root+orient*set.lip
    end
    local buried=min(1,max(0,(top-set.bottom+.04)*5))
    if set.root and waveAge<.16 and waveGain>0 then
      local bottom=pos.z+set.root.z+set.bottom-set.base.z
      buried=max(buried,min(1,max(0,(waveZ-bottom+.04)*5)))
    end
    local impact=kind=='nose' and plunge or plunge*buried
    local flakes=storm
    if exposed and storm>0 and set.root then flakes=storm*catchRate(set,orient,velocity,dt) end
    local gain=(.018*flakes+.13*impact)*(c.bodyBuildSpeed or 1)
    local shed=.000045*speed*speed
    if speed>15 and kind~='nose' then shed=shed*1.6 end
    if set.root then
      erode(set,gain,shed,.002*melt,dt)
      set.shift=set.amount>0 and set.shift*math.exp(-dt*gain) or 0
    else
      release(set,set.amount*set.capacity+set.falling)
      set.amount,set.shift,set.falling=0,0,0
    end
  end
  if coats.hood or coats.glass or coats.grille or coats.roof then
    local inverse=orient:inversed()
    local gravity=inverse*vec3(0,0,-9.81)
    local force=gravity+inverse*inertia
    local wet=min(1,max(0,melt*.55))
    local wind=.0015*max(0,-(inverse*velocity).y)^2
    -- Lower surfaces first, so a packet cannot cross two edges in one frame.
    slide(coats.grille,force,gravity,dt,wet,0)
    slide(coats.hood,force,gravity,dt,wet,wind)
    slide(coats.glass,force,gravity,dt,wet,wind)
    slide(coats.roof,force,gravity,dt,wet,wind)
  end
  for _,set in pairs(coats) do
    if launch(set,dt,land) and set.origin then
      drop(set,set.origin,velocity,set.height,.72)
    end
    if not near or not set.root or set.empty or set.amount<.08 then
      show(set,false)
    elseif set.obj or canBuild then
      if not set.obj then set.obj,canBuild=buildPanel(set),false end
      if set.obj then
        local offset=set.down*set.shift-set.axis*(set.skin*(.78-set.amount))
        move(set,pos+set.root+orient*offset,orient)
      end
    end
  end
end

-- Credit the ground exactly what fits into the recesses. All limits
-- are in m³, so one sweep and several shorter sweeps share a budget.
local function catch(t,volume)
  if not t or volume<=0 then return 0 end
  local amount=min(1-t.amount,volume/t.capacity)
  t.amount=t.amount+amount
  return amount*t.capacity
end

-- Pre-impact support also includes a small approach margin for the solver.
-- Require actual immersion. The moving bank itself stays in the field.
function M.sweep(packet,heights,available)
  if failed then return 0 end
  waveZ,waveAge,waveGain=-math.huge,1,0
  local vx,vy=tonumber(packet.vx) or 0,tonumber(packet.vy) or 0
  local speed=vx*(tonumber(packet.fx) or 0)+vy*(tonumber(packet.fy) or 0)
  if not (speed>=.4 and speed<500) then return 0 end
  local peak,gain=-math.huge,0
  for i=1,#packet,4 do
    local id,z=packet[i],packet[i+3]
    local h=heights[id]
    if h and id>=0 and h>z then
      peak=max(peak,h)
      gain=max(gain,min(12,speed)*min(1,.35+(h-z)*2))
    end
  end
  if gain==0 then return 0 end
  waveZ,waveAge=peak+min(.22,.0012*speed*speed),0
  if available==nil then waveGain=gain return 0 end
  local c=cfg and cfg.values
  if not (available>0 and coats and c and c.bodySnow) then return 0 end
  local volume=available*min(.12,.026*(c.bodyBuildSpeed or 1))
  local total=0
  for kind,set in pairs(coats) do
    if set.root and not set.empty then
      local buried=min(1,max(0,(waveZ-set.origin.z)/max(.10,set.top-set.bottom)))
      local share=kind=='nose' and .6 or kind=='grille' and .25 or kind=='hood' and .14 or kind=='glass' and .01 or 0
      total=total+catch(set,volume*buried*share)
    end
  end
  return total
end

function M.contact(id,x,y,h,width,slip,depth,fresh,available)
  if failed or id<0 or id>=8 or depth<=0 then return 0 end
  local s = stations[id]
  if not s then
    s = {id=id,width=width,wheel={amount=0},body={amount=0}}
    stations[id] = s
  end
  s.age,s.slip,s.powder = 0,min(25,abs(slip)),min(1,depth/.14)*(.2+.8*fresh)
  s.height=depth*(.08+.92*fresh)
  s.metered=available~=nil
  if not (available and available>0 and s.ready) then return 0 end
  local c=cfg.values
  local captured=0
  if c.tyreSnow then
    captured=catch(s.wheel,available*min(.08,.006*(c.tyreBuildSpeed or 1)))
  end
  if c.bodySnow and s.anchor then
    captured=captured+catch(s.body,available*min(.05,.003*(c.bodyBuildSpeed or 1)))
  end
  return captured
end

local function tick(v,dt,land,precipitation)
  if hidden>0 then hidden=hidden-1 end
  if not next(stations) and not coats and waveAge>=.16 and not (precipitation and precipitation>0) then return end
  if not cfg then cfg=require('snowWeather/settings') end
  local c=cfg.values
  if not c or not (c.tyreSnow or c.bodySnow) then
    if group or coats then M.reset() else stations={} end
    return
  end
  local pos,velocity=vec3(v:getPosition()),vec3(v:getVelocity())
  dt = min(.25,max(0,dt))
  local speed = min(90,velocity:length())
  local camera=core_camera and core_camera.getPosition or getCameraPosition
  local near = hidden==0 and (not camera or (vec3(camera())-pos):squaredLength()<55^2)
  local orient,vd,canBuild = nil,nil,true
  local top,plunge=-math.huge,waveAge<.16 and waveGain or 0
  waveAge=waveAge+dt
  local storm=precipitation or (c.snowfall and min(1,max(0,c.intensity or 0)) or 0)
  -- Collision triangles are also needed while parked under snowfall
  -- and when the bumper meets a drift before the first tyre report.
  if c.bodySnow and not coats and (storm>0 or waveAge<.42) then
    local data=core_vehicle_manager and core_vehicle_manager.getVehicleData(v:getID())
    vd=data and data.vdata
    if vd then coats=panels(vd) end
  end
  local spray,sideways
  sprayClock=sprayClock+dt
  count = 0
  for _,s in pairs(stations) do
    local slip = s.age<.09 and s.slip or 0
    local gain = s.age<.09 and speed+slip>.3 and min(12,speed+.5*slip)*s.powder or 0
    s.age = s.age+dt
    if s.ready==nil and (gain>0 or storm>0 or s.metered) then
      if not vd then
        local data=core_vehicle_manager and core_vehicle_manager.getVehicleData(v:getID())
        vd=data and data.vdata or {}
      end
      s.ready=prepare(s,v,vd)
      if s.ready and not coats then coats=panels(vd) end
    end
    if s.ready then
      local w,b = s.wheel,s.body
      if s.age<=dt+.09 then
        top=max(top,s.ground+s.height)
        if not s.metered then plunge=max(plunge,gain*min(1,s.height/.45)) end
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
      -- A metered contact already transferred its share of the cut.
      -- Do not credit it again on subsequent render frames.
      local legacy=s.metered and 0 or gain
      if c.tyreSnow then
        erode(w,legacy*.067*(c.tyreBuildSpeed or 1),shed,0,dt)
        if launch(w,dt,land) then
          local a=vec3(v:getNodePosition(s.a))
          local axle=(vec3(v:getNodePosition(s.b))-a):normalized()
          drop(w,pos+a+axle*(s.offset+s.out*.5*s.width),velocity,s.radius,.32)
        end
      else w.amount,w.air,w.loose=0,nil,nil end
      if c.bodySnow and s.anchor then
        erode(b,legacy*.024*(c.bodyBuildSpeed or 1),.000025*speed*speed,melt,dt)
        if launch(b,dt,land) then
          drop(b,pos+vec3(v:getNodePosition(s.anchor)),velocity,s.radius*.6,.55)
        end
      else b.amount,b.air,b.loose=0,nil,nil end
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
    if precipitation==nil and top==-math.huge then storm=0 end
    updatePanels(v,pos,near,canBuild,orient,velocity,speed,dt,c,storm,top,plunge,land,precipitation~=nil)
  end
end

function M.reset()
  lastVelocity,inertia=nil,nil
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

function M.update(v,dt,land,precipitation)
  if failed then return end
  local ok,err = pcall(tick,v,dt,land,precipitation)
  if not ok then
    pcall(M.reset)
    failed = true
    if log then log('W','snowpackClumps',tostring(err)) end
  end
end

function M.count() return count end
-- Equivalent m³ attached to the car and between surfaces, respectively.
function M.inventory()
  local held,moving=0,0
  local function add(t)
    held=held+t.amount*(t.capacity or 0)
    moving=moving+(t.falling or 0)+(t.loose or 0)+(t.air and t.air.volume or 0)
  end
  for _,s in pairs(stations) do add(s.wheel) add(s.body) end
  for _,set in pairs(coats or {}) do add(set) end
  return held,moving
end
-- Diagnostics only. A missing key indicates an unsupported panel.
function M.status()
  local panels={}
  for kind,set in pairs(coats or {}) do
    panels[kind]={amount=set.amount,shift=set.shift,flow=set.falling,
      to=set.target and set.target.kind,attached=set.root~=nil and not set.empty}
  end
  return panels
end
return M
