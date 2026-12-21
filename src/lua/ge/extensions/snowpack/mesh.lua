-- Moving window of world-space, non-colliding ProceduralMeshes. Untouched
-- tiles use 8x8 quads. Tracks use 20x20 or 40x40 with stitched edges.
local drift = require('snowpack/powder')
local field = require('snowpack/field')
local preview = require('snowpack/preview')
local granular = require('snowpack/granular')
local surface = require('snowpack/surface')
local roads = require('snowpack/roads')
local edges = require('snowpack/edges')
local contour = require('snowpack/contour')
local distant = require('snowpack/distant')
local farLive,viewRange=0,190
local stage,drop
local M = {}
local floor, min, max, abs, sqrt, sin = math.floor, math.min, math.max, math.abs, math.sqrt, math.sin
local key, size, fine = field.key, field.size, field.n
local coarse, radius = 8, 3
local GROUP, MAT = 'Snowpack3DTransientGeometry', 'Snowpack3DOutdoorPowder'
local tiles, centreX, centreY, group = {}
local previous, pending = {}, {}
local tracks, trackCount = {}, 0
local remote, remoteCount = {}, 0
local frame, slow = 0, 0
local uploadDelay = 2
local triangles=0
local priorX,priorY,still
local settling,renderClock={},0
local depth, builds, live, material, hiddenFrames = 0, 0, 0, MAT, 0
local carX,carY
local leadX,leadY=0,0
local allocations = {}

local function makeMaterial(name,color)
  if scenetree.findObject(name) then return end
  local m = createObject('Material')
  local art = '/art/snowWeather/terrain/'
  local properties = {
    mapTo = name, version = '1.5', activeLayers = '1', doubleSided = '0',
    baseColorFactor = color, metallicFactor = '0', roughnessFactor = '1',
    roughnessMap = art .. 'snowwx_mesh_r.data.png', useAnisotropic = '1',
    baseColorMap = art .. 'snowwx_v1_diffuse.color.png',
    normalMap = art .. 'snowwx_detail_nm.normal.png'
  }
  for k, v in pairs(properties) do m:setField(k, 0, v) end
  m.canSave = false
  m:registerObject(name)
end
local function ensureMaterial()
  material = scenetree.findObject('snowwx_groundSnow') and 'snowwx_groundSnow' or MAT
  if material==MAT then makeMaterial(MAT,'1 1 1 1') end
  if roads.enabled() then makeMaterial(edges.silt,'0.915 0.908 0.90 1') end
end

local function deleteObject(name)
  local obj = scenetree.findObject(name)
  if obj then obj:delete() end
end

function M.reset(release)
  granular.reset()
  distant.reset()
  surface.resetCanopy()
  triangles=0
  priorX,priorY,still=nil,nil,0
  settling,renderClock={},0
  carX,carY=nil,nil
  leadX,leadY=0,0
  farLive=0
  deleteObject(GROUP)
  hiddenFrames = 0
  tiles, centreX, centreY, group, builds, live = {}, nil, nil, nil, 0, 0
  previous, pending = {}, {}
  tracks, trackCount = {}, 0
  remote, remoteCount = {}, 0
  frame, slow = 0, 0
  if release then
    deleteObject(MAT)
    deleteObject(edges.silt)
    allocations = {}
  end
end

-- ProceduralMesh in 0.41 accepts a dynamic 'collisionType' string but
-- still bakes the visible LOD on a static-world rebuild. Hidden objects
-- are excluded. Keep the CPU height field and GPU buffers intact.
local function mask(t,value)
  if t.mesh then t.mesh:setHidden(value) end
  if t.follow then t.follow:setHidden(value) end
  if t.spare and t.due and not t.blank then t.spare:setHidden(value) end
end
local function hide(value)
  for _,t in pairs(tiles) do mask(t,value) end
  for _,t in ipairs(previous) do mask(t,value) end
  for _,t in pairs(tracks) do mask(t,value) end
  distant.mask(mask,value)
end
function M.beforeCollision()
  if surface.hideCanopy then surface.hideCanopy() end
  if live+farLive > 0 or next(pending) then
    hide(true)
    hiddenFrames = 2
  end
end

-- The parent reloads static collision synchronously. Restore visibility
-- in the same frame and revisit previously empty patches as data arrives.
function M.afterCollision()
  if hiddenFrames==0 then return end
  hide(false)
  hiddenFrames=0
  for _,t in pairs(tiles) do
    if not t.mesh or t.retry then t.retry=frame+1 end
  end
end

-- If a late road mesh changes the height or mask under a loaded wheel,
-- re-sample that entire tile. Never carve through a sheltered / dry area.
function M.confirm(x,y,h)
  local t=tiles[key(floor(x/size),floor(y/size))]
  if not t then return end
  if t.near then t.wheelFrame=frame+1 end
  if frame<(t.confirmed or 0) then return end
  local i=floor((x-t.x)*coarse/size+.5)
  local j=floor((y-t.y)*coarse/size+.5)
  local k=j*(coarse+1)+i+1
  if not t.base[k] or abs(t.base[k]-h)>.24 or t.powder[k]<.003 then
    t.confirmed,t.retry,t.dirty,t.stamped=frame+15,frame,true,true
    t.groundHint=h
  end
end

-- The solver uses the same cached, repaired ground and exposure samples as
-- rendering. It never raycasts per grain or reads the visible mesh back.
local function columnDepth(gx,gy)
  local tx,ty=floor(gx/fine),floor(gy/fine)
  local t=tiles[key(tx,ty)]
  if not t or not t.base then return end
  local x,y=(gx-tx*fine)*coarse/fine,(gy-ty*fine)*coarse/fine
  local i,j=floor(x),floor(y)
  if not t.cells[j*coarse+i+1] then return end
  local k=j*(coarse+1)+i+1
  local u,v=x-i,y-j
  local a,b,c,d=(1-u)*(1-v),u*(1-v),(1-u)*v,u*v
  local h,p=t.base,t.powder
  return a*h[k]+b*h[k+1]+c*h[k+coarse+1]+d*h[k+coarse+2],
    (a*p[k]+b*p[k+1]+c*p[k+coarse+1]+d*p[k+coarse+2])*depth/t.sampleDepth
end
function M.start(metres, road, range)
  M.reset(false)
  granular.reset(columnDepth)
  surface.prepare(road)
  ensureMaterial()
  depth = metres
  viewRange=range or 190
  distant.start(depth,material,stage,drop,viewRange)
  group = createObject('SimGroup')
  group:registerObject(GROUP)
  group.canSave = false
  scenetree.MissionGroup:addObject(group.obj or group)
end

-- Snowfall changes depth without invalidating the static ground,
-- catalogue of tracks or pending GPU uploads.
function M.setDepth(metres)
  if not group or metres<=0 or depth==metres then return end
  depth=metres
  for _,t in pairs(tiles) do t.dirty=true end
  for _,t in pairs(tracks) do t.revisit=0 end
  distant.setDepth(metres)
end

drop=function(t)
  if t.mesh then
    t.mesh:delete()
    t.mesh=nil
    if t.distant then farLive=farLive-1 else live=live-1 end
  end
  if t.spare then t.spare:delete() end
  if t.follow then t.follow:delete() end
  if t.recycle then t.recycle:delete() end
  t.follow,t.recycle=nil,nil
  t.spare, t.due = nil, nil
  pending[t] = nil
end

-- Each coarse vertex has a static height and a maximum available thickness.
-- Skip missing samples, cliff edges and transitions to a different storey.
local function sample(t, px, py, pz)
  local step, stride = size / coarse, coarse + 1
  local base, powder, cells, misses = {}, {}, {}, 0
  local dirt,roof=roads.enabled() and {} or nil,nil
  local road=false
  for j = 0, coarse do
    for i = 0, coarse do
      local x, y = t.x + i * step, t.y + j * step
      local rise = 1.15 + min(3.6, 0.37 * sqrt((px - x)^2 + (py - y)^2))
      local h,mask,amount,upper
      if t.groundHint then
        h,mask,amount,upper=surface.probe(x,y,t.groundHint,.78)
      end
      if not h then h,mask,amount,upper=surface.probe(x,y,pz,rise) end
      -- At a tunnel mouth the first ray can start inside the approach
      -- embankment even beside the car. Only retry failed render probes.
      if not h then h,mask,amount,upper=surface.probe(x,y,pz,7.25) end
      if upper then h,mask,amount,upper=surface.deck(x,y,h,mask,amount,upper,step) end
      local index = j * stride + i + 1
      if dirt then
        dirt[index]=amount or 0
        if dirt[index]>.02 then road=true end
      end
      if upper then roof=roof or {} roof[index]=upper end
      base[index] = h
      powder[index] = mask * depth
    end
  end
  local broken
  misses,broken = surface.repair(base,powder,cells,coarse,step,t.x,t.y,depth,dirt)
  surface.scatter(base,powder,coarse,step,t.x,t.y,depth)
  if broken then surface.soften(base,powder,coarse,step) end
  t.contour=broken and contour.sample(base,cells,coarse,step,t.x,t.y,nil,powder)
  t.eaves=contour.roof(roof,coarse,step,t.x,t.y,edges.prune)
  t.shiftX,t.shiftY=nil,nil
  if broken and not t.contour then t.shiftX,t.shiftY=edges.round(base,powder,cells,coarse,step,t.x,t.y) end
  t.dirt,t.roof,t.sampleDepth=road and dirt or nil,roof,depth
  t.base, t.powder, t.cells = base, powder, cells
  local U,V=t.U or {},t.V or {}
  if not t.U then
    for j=0,coarse do
      for i=0,coarse do
        local k=j*stride+i+1
        U[k],V[k]=drift.uv(t.x+i*step,t.y+j*step)
      end
    end
  end
  t.U,t.V=U,V
  t.backoff=misses>0 and min(300,2*(t.backoff or 8)) or nil
  t.retry = t.backoff and frame+t.backoff or nil
  t.hint,t.groundHint=pz,nil
end

-- Scratch tables are shared across rebuilds. createMesh copies their contents.
local function scratch(n)
  local pool = allocations[n]
  if pool then return pool end
  local part = {material=MAT, verts={}, normals={}, uvs={}, faces={}}
  local lookup = {}
  for i = 1, (n+1)^2 do
    part.verts[i], part.normals[i], part.uvs[i] = {x=0,y=0,z=0}, {x=0,y=0,z=1}, {u=0,v=0}
    lookup[i] = {v=i-1, n=i-1, u=i-1}
  end
  pool = {part=part, lod={{part}}, draw={}, corner=lookup, visible={}, base={}, valid={}}
  allocations[n] = pool
  return pool
end

local function mix(a,b,c,d,u,v)
  return (a + (b-a)*u)*(1-v) + (c + (d-c)*u)*v
end

-- With distance rendering off, only the single
-- outer strip changes height as the window moves. Inner seams stay put.
local function fade(t)
  if viewRange>0 or not t.edge then t.scale=t.powder return end
  if t.scale == t.powder then t.scale=nil end
  local scale = t.scale or {}
  t.scale = scale
  local k = 0
  for j = 0, coarse do
    for i = 0, coarse do
      k = k + 1
      local dx, dy = t.tx - centreX + i/coarse - 0.5, t.ty - centreY + j/coarse - 0.5
      local m = field.smooth(radius+0.5-abs(dx))*field.smooth(radius+0.5-abs(dy))
      scale[k] = t.powder[k] * m
    end
  end
end

local function vertices(t, history, n, pool)
  local P, H, corner, verts, uvs = t.scale, t.base, coarse+1, pool.part.verts, pool.part.uvs
  local div, step, k = n/coarse, size/n, 0
  local U,V=t.U,t.V
  local dx,dy,dirt,roof=t.shiftX,t.shiftY,t.dirt,t.roof
  local factor=depth/t.sampleDepth
  if dirt then pool.stain=pool.stain or {} end
  if roof then pool.upper=pool.upper or {} end
  for j = 0, n do
    local y = t.y + j*step
    local row = min(coarse-1, floor(j/div))
    local v = j/div-row
    for i = 0, n do
      k = k + 1
      local x, col = t.x + i*step, min(coarse-1, floor(i/div))
      local u = i/div-col
      local a = row*corner+col+1
      local b, c, d = a+1, a+corner, a+corner+1
      local fallback = H[a] or H[b] or H[c] or H[d] or t.hint
      local base = mix(H[a] or fallback, H[b] or fallback, H[c] or fallback, H[d] or fallback, u,v)
      local thick = mix(P[a],P[b],P[c],P[d],u,v)*factor
      local change = history and field.filtered(history, j*(fine/n)*(fine+1)+i*(fine/n)+1, base,depth) or 0
      if t.grooves and thick>.003 then change=preview.sample(t.grooves,x,y,base,change) end
      local p, tex = verts[k], uvs[k]
      p.x, p.y = x, y
      if dx then
        p.x=x+mix(dx[a] or 0,dx[b] or 0,dx[c] or 0,dx[d] or 0,u,v)
        p.y=y+mix(dy[a] or 0,dy[b] or 0,dy[c] or 0,dy[d] or 0,u,v)
      end
      if dirt then pool.stain[k]=mix(dirt[a],dirt[b],dirt[c],dirt[d],u,v) end
      if roof then
        local valid=(u==1 or v==1 or roof[a]) and (u==0 or v==1 or roof[b])
          and (u==1 or v==0 or roof[c]) and (u==0 or v==0 or roof[d])
        pool.upper[k]=valid and mix(roof[a] or 0,roof[b] or 0,roof[c] or 0,roof[d] or 0,u,v)
      end
      p.z = base + (thick > 0.003 and max(0.005, thick*(1+change)) or -0.015)
      tex.u,tex.v=mix(U[a],U[b],U[c],U[d],u,v),mix(V[a],V[b],V[c],V[d],u,v)
      if change~=0 then
        -- A top-down UV projection stretches the full bank over a few
        -- centimetres of texture. Give cuts and piles their own vertical
        -- travel, continuous with the untouched snow at either shoulder.
        local h=p.z-base-thick
        tex.u=tex.u+h*(.218+.047*h)
        tex.v=tex.v+h*(.123-.077*h)
      end
      pool.visible[k] = thick > 0.003
      pool.base[k] = base
      -- A sample on a valid cell's boundary is usable even when the
      -- neighbouring coarse cell is missing.
      pool.valid[k] = (u==1 or H[a]) and (u==0 or H[b])
        and (v==0 or ((u==1 or H[c]) and (u==0 or H[d])))
      if v == 1 then pool.valid[k] = (u==1 or H[c]) and (u==0 or H[d]) end
    end
  end
end

-- Tyre tiles can be drawn at either 8 or 16 cm. Odd samples on a fine
-- border must lie exactly on the coarse segment, even on a steep bank.
-- Otherwise the gap-filling skirt sticks up like a fin at every crossing.
local function stitch(pool,n)
  local v,uv=pool.part.verts,pool.part.uvs
  local function line(k,offset)
    if not pool.visible[k] or not (pool.valid[k-offset] and pool.valid[k+offset]) then return end
    local a,b=uv[k-offset],uv[k+offset]
    local p,q=v[k-offset],v[k+offset]
    if abs(pool.base[k-offset]-pool.base[k+offset])>.24 then return end
    v[k].z=(p.z+q.z)*.5
    uv[k].u,uv[k].v=(a.u+b.u)*.5,(a.v+b.v)*.5
  end
  local side=n+1
  for i=1,n-1,2 do
    line(1+i,1)
    line(1+i+n*side,1)
    line(1+i*side,side)
    line(side+i*side,side)
  end
end

local function geometry(t, history, low)
  -- The 20-cell grid straddles the 8-cell static grid. Keep whole
  -- subdivisions where a partial cell must meet a cut exactly.
  local n = (history or t.grooves) and (low and not (t.contour or t.eaves) and fine/2 or fine) or coarse
  local pool = scratch(n)
  local part, corners, visible, good, base = pool.part, pool.corner, pool.visible, pool.valid, pool.base
  part.material = material
  local verts, normals, faces = part.verts, part.normals, part.faces
  local side, div, step = n+1, n/coarse, size/n
  vertices(t, history, n, pool)
  if n==fine then stitch(pool,n) end
  local nf, k = 0, 0
  for j = 0, n do
    for i = 0, n do
      k = k+1
      local l = i>0 and good[k-1] and abs(base[k-1]-base[k]) < 1.2*step and k-1 or k
      local r = i<n and good[k+1] and abs(base[k+1]-base[k]) < 1.2*step and k+1 or k
      local s = j>0 and good[k-side] and abs(base[k-side]-base[k]) < 1.2*step and k-side or k
      local u = j<n and good[k+side] and abs(base[k+side]-base[k]) < 1.2*step and k+side or k
      local nx = (verts[l].z - verts[r].z) / (max(1,r-l)*step)
      local ny = (verts[s].z - verts[u].z) / (max(1,(u-s)/side)*step)
      local iz = 1 / sqrt(1 + nx*nx + ny*ny)
      local normal = normals[k]
      normal.x, normal.y, normal.z = nx*iz, ny*iz, iz
      if i<n and j<n then pool.draw[j*n+i+1]=false end
      if i<n and j<n and t.cells[floor(j/div)*coarse+floor(i/div)+1]
        and (visible[k] or visible[k+1] or visible[k+side] or visible[k+side+1]) then
        pool.draw[j*n+i+1]=true
        -- BeamNG uses clockwise front faces as viewed from above.
        local a,b,c,d = corners[k],corners[k+side],corners[k+side+1],corners[k+1]
        -- Connect the closest elevations. A fixed diagonal cuts across
        -- one direction of travel and produces regularly spaced spikes.
        if abs(verts[k].z-verts[k+side+1].z)>abs(verts[k+side].z-verts[k+1].z) then
          faces[nf+1],faces[nf+2],faces[nf+3] = d,a,b
          faces[nf+4],faces[nf+5],faces[nf+6] = b,c,d
        else
          faces[nf+1],faces[nf+2],faces[nf+3] = a,b,c
          faces[nf+4],faces[nf+5],faces[nf+6] = a,c,d
        end
        nf = nf + 6
      end
    end
  end
  for i = #faces, nf+1, -1 do faces[i] = nil end
  if nf > 0 or t.roof then
    edges.finish(pool,n,step,t.dirt and pool.stain,t.roof and pool.upper,depth)
    local data=contour.finish(pool,t,coarse,depth,history)
    if data[1][1] then return data end
  end
end

-- Hidden ProceduralMeshes may defer rendering until first shown. Submit
-- the replacement visibly and keep the last complete surface for two
-- frames. At low FPS one extra rotating buffer can accept a fresh stamp
-- while the previous revision is still being prepared for display.
stage=function(t, data)
  if not data and (not t.mesh or t.due) then return end
  local following=t.due~=nil
  if data then
    local nextMesh
    if following then nextMesh,t.recycle=t.recycle,nil else nextMesh=t.spare end
    if not nextMesh then
      nextMesh = createObject('ProceduralMesh')
      nextMesh:registerObject('')
      nextMesh.canSave = false
      -- DecalRoad patches and lane paint belong to the buried road only.
      nextMesh.decalSurface = '0'
      nextMesh:setField('collisionType',0,'None')
      group:addObject(nextMesh.obj or nextMesh)
    end
    if following then t.follow=nextMesh else t.spare=nextMesh end
    nextMesh:setHidden(false)
    nextMesh:createMesh(data)
    builds = builds+1
    for _,q in ipairs(data[1]) do triangles=triangles+#q.faces/3 end
  end
  if following then t.followDue=frame+uploadDelay return end
  t.due, t.blank = frame+uploadDelay, not data
  pending[t] = true
end

local function publish()
  for t in pairs(pending) do
    if t.due <= frame then
      if t.blank then
        drop(t)
      else
        if t.mesh then t.mesh:setHidden(true)
        elseif t.distant then farLive=farLive+1 else live=live+1 end
        if t.follow then
          t.recycle,t.mesh,t.spare,t.due=t.mesh,t.spare,t.follow,t.followDue
          t.follow,t.followDue=nil,nil
        else
          t.mesh, t.spare, t.due = t.spare, t.mesh, nil
          pending[t] = nil
        end
      end
    end
  end
  for i=#previous,1,-1 do
    local t=previous[i]
    if t.retireAt<=frame then
      drop(t)
      previous[i]=previous[#previous]
      previous[#previous]=nil
    end
  end
end

-- Hysteresis prevents suspension jitter or reversing on a grid line from
-- toggling the entire window between two adjacent centres.
local function locate(x, current)
  local q=x/size
  if current and abs(q-current-0.5)<0.58 then return current end
  return floor(q)
end

-- Preload about a quarter second of travel. Smooth the offset in metres
-- so a change in frame rate, braking or reversing does not jerk the grid.
-- Only the window moves ahead. Stamps always use measured contact points.
local function lead(dx,dy,dt)
  if not dt or dt<=0 then return end
  local distance=sqrt(dx*dx+dy*dy)
  local scale=distance>.004 and min(.24/dt,8/distance) or 0
  local blend=1-math.exp(-dt/.1)
  leadX=leadX+(dx*scale-leadX)*blend
  leadY=leadY+(dy*scale-leadY)*blend
end

local function retire(t)
  -- A departing track is covered by its broad block again after its upload.
  -- Leave its last complete mesh standing until that point.
  if t.cut then distant.track(t.tx,t.ty,false) end
  t.retireAt=frame+uploadDelay+2
  previous[#previous+1]=t
end

local function releaseTrack(t)
  tracks[t.k]=nil
  trackCount=trackCount-1
  retire(t)
end

-- Keep the actual mesh and sampled ground at the boundary. Merely changing
-- ownership requires neither a new upload nor a second cast.
local function keepTrack(t)
  if t.drawnGrooves then t.dirty=true end
  t.grooves,t.drawnGrooves=nil,nil
  if viewRange==0 or not t.cut or not field.lookup(t.k) then retire(t) return end
  if trackCount>=88 then
    local oldest
    for _,q in pairs(tracks) do if not oldest or q.age<oldest.age then oldest=q end end
    releaseTrack(oldest)
  end
  tracks[t.k],t.age=t,frame
  t.revisit=(t.dirty or t.settling) and field.now() or field.now()+.055
  t.settling=nil
  trackCount=trackCount+1
end

-- Non-player stamps can arrive well beyond the player's 7x7 patch.
-- Coalesce changes by field key and share the existing trail mesh limit.
-- The far mesh stays intact until a replacement is ready for upload.
local function enqueueRemote(k)
  if viewRange==0 or remote[k] or remoteCount>=88 or not field.lookup(k) then return end
  local tx=floor(k/key(1,0)+.5)
  local ty=k-key(tx,0)
  remote[k]={tx=tx,ty=ty,since=frame}
  remoteCount=remoteCount+1
end

local function updateRemote(px,py,pz)
  local limit=min(58,viewRange*.82)
  local chosen,best=nil,math.huge
  for k,q in pairs(remote) do
    local dist=((q.tx+.5)*size-px)^2+((q.ty+.5)*size-py)^2
    if tiles[k] or dist>limit*limit or not field.lookup(k) then
      remote[k],remoteCount=nil,remoteCount-1
    elseif not tracks[k] or not tracks[k].due then
      local score=dist-(frame-q.since)*90
      if score<best then chosen,best=k,score end
    end
  end
  if not chosen then return false end
  local q,t,h=remote[chosen],tracks[chosen],field.lookup(chosen)
  remote[chosen],remoteCount=nil,remoteCount-1
  if t then
    stage(t,geometry(t,h,true))
    t.age,t.revisit=frame,field.now()+.055
  else
    local i=next(h.amount)
    if not i then return true end
    t={k=chosen,tx=q.tx,ty=q.ty,x=q.tx*size,y=q.ty*size,groundHint=h.z[i]}
    sample(t,px,py,pz)
    fade(t)
    local data=geometry(t,h,true)
    if data then
      stage(t,data)
      distant.track(q.tx,q.ty,true)
      t.cut=true
      keepTrack(t)
    end
  end
  return true
end

local function move(px,py,pz)
  local x,y=locate(px,carX),locate(py,carY)
  -- Keep the 3x3 core on the car, inside the 7x7 patch. With the distant
  -- grid disabled the outside strip fades out, so reserve that strip too.
  local shift=radius-(viewRange==0 and 2 or 1)
  local cx=max(x-shift,min(x+shift,locate(px+leadX,centreX)))
  local cy=max(y-shift,min(y+shift,locate(py+leadY,centreY)))
  if centreX==cx and centreY==cy and carX==x and carY==y then return end
  carX,carY=x,y
  centreX,centreY=cx,cy
  local limit=min(120,viewRange*.62)
  for _,t in pairs(tracks) do
    if ((t.tx-cx)^2+(t.ty-cy)^2)*size*size>limit*limit or not field.lookup(t.k) then
      releaseTrack(t)
    end
  end
  local old=tiles
  tiles={}
  for dy=-radius,radius do
    for dx=-radius,radius do
      local tx,ty=cx+dx,cy+dy
      local k=key(tx,ty)
      local t=old[k]
      old[k]=nil
      if not t and tracks[k] then
        t=tracks[k]
        tracks[k],trackCount=nil,trackCount-1
      end
      local edge=viewRange==0 and max(abs(dx),abs(dy))==radius
      local near=abs(tx-carX)<=1 and abs(ty-carY)<=1
      if not t then
        t={tx=tx,ty=ty,x=tx*size,y=ty*size,k=k,edge=edge}
        sample(t,px,py,pz)
        fade(t)
        local h=field.lookup(k)
        local data=geometry(t,h,true)
        stage(t,data)
        -- The far grid cannot resolve the preploughed lanes. Cut it
        -- away under the whole road tile, not only after the first tyre.
        if (h or t.dirt or t.contour) and data then
          distant.track(tx,ty,true)
          t.cut,t.dirty=true,h~=nil
        end
      else
        if edge or t.edge then t.edge,t.dirty=edge,true fade(t) end
        if near and not t.near and (t.retry or abs((t.base[41] or pz)-pz)>1.65) then
          sample(t,px,py,pz)
          fade(t)
          t.dirty=true
        end
      end
      tiles[k],t.near=t,near
    end
  end
  for _,t in pairs(old) do keepTrack(t) end
end

local function refresh(t,px,py,pz)
  if t.retry and frame>=t.retry then
    sample(t,px,py,pz)
    fade(t)
  end
  local history=field.lookup(t.k)
  -- Keep full resolution in the displacement field. Use the stitched
  -- 16 cm mesh during travel, then restore the 8 cm view at rest.
  local low=still<5 or not t.near
  local data=geometry(t,history,low)
  if data or not t.retry then
    stage(t,data)
    local cut=data and (history or t.grooves or t.dirt or t.contour) and true or false
    t.drawnGrooves=t.grooves~=nil
    if cut~=t.cut and (cut or t.cut) then distant.track(t.tx,t.ty,cut) end
    t.cut=cut
    t.refine=low and history~=nil
  end
  t.revisit=history and field.now()+0.035 or nil
  t.wait,t.dirty,t.stamped,t.settling=0,false,false,nil
  t.lastDraw=renderClock
end

function M.update(px,py,pz,dirty,dt,sim,wheels,time,lastReport)
  if not group then return end
  if hiddenFrames>0 then
    hiddenFrames=hiddenFrames-1
    if hiddenFrames>0 then return end
    hide(false)
  end
  frame=frame+1
  surface.updateCanopy(depth,dt,sim)
  local dx,dy=px-(priorX or px),py-(priorY or py)
  local movement=dx*dx+dy*dy
  local fast=movement>.45^2
  still=movement<max(.00025,.06*(sim or 0))^2 and min(5,still+1) or 0
  priorX,priorY=px,py
  slow=((dt or 0)>.024 or fast) and 14 or max(0,slow-1)
  publish()
  lead(dx,dy,dt)
  move(px,py,pz)
  preview.prepare(tiles,wheels,time,dx,dy,sim,frame,lastReport)
  renderClock=renderClock+(sim or 0)
  -- Relaxation can touch many old tiles every tick. A wheel or bumper
  -- crossing one of these tiles must always take priority over that work.
  granular.update(sim or 0,settling)
  for k in pairs(settling) do
    local t=tiles[k]
    if t then t.settling=true else enqueueRemote(k) end
    settling[k]=nil
  end
  for k in pairs(dirty) do
    local t=tiles[k]
    if t then t.dirty,t.stamped=true,true
    else enqueueRemote(k) end
    dirty[k]=nil
  end
  local now=field.now()
  local best,budget=0,3
  local longStep=movement>1.2^2
  local contactBudget=longStep and 6 or 4
  for _,t in pairs(tiles) do
    if (t.revisit and now>=t.revisit) or (t.retry and frame>=t.retry)
        or (t.refine and still>=5 and t.near)
        or (t.settling and (not t.lastDraw or renderClock-t.lastDraw>=(t.near and .060 or .12))) then
      t.dirty=true
    end
    if t.dirty then
      t.wait=(t.wait or 0)+1
      local d2=(t.x+size*.5-px)^2+(t.y+size*.5-py)^2
      local fresh=t.stamped and (t.wheelFrame==frame and 194 or 160) or 0
      -- At 120 km/h the tyre can reach a tile outside the current 3x3
      -- core by the time the GPU displays this mesh. Submit its tip first
      -- so that the distant layer's corresponding cutout is ready too.
      if t.tip==frame then fresh=250 end
      -- When both axles straddle a seam, put the leading tyres first.
      -- A waiting tile can use the fourth slot on the following frame.
      t.leading=t.wheelFrame==frame and (t.x+size*.5-px)*dx+(t.y+size*.5-py)*dy>=0
      if fast and t.leading then fresh=fresh+32 end
      t.priority=d2-fresh-t.wait*6
    end
  end
  -- A fresh stamp can use the rotating buffer while the previous revision
  -- is uploading. Reserve extra slots only for fresh contacts at the
  -- car, especially across a long frame. A newly sampled tile already
  -- includes this frame's history, so never submit it twice in one frame.
  for i=1,contactBudget do
    local nextTile
    for _,t in pairs(tiles) do
      if t.dirty and (i<=budget or t.tip==frame or (t.stamped and t.near and
          (not fast or longStep or t.leading or t.wait>1))) and
          (not t.due or (t.stamped and not t.blank and not t.follow and t.due<frame+uploadDelay)) and
          (not nextTile or t.priority<nextTile.priority) then nextTile=t end
    end
    if not nextTile then break end
    refresh(nextTile,px,py,pz)
    best=best+1
  end
  -- At most one background trail build. Keep periodic capacity for
  -- expired tracks even with a continuous stream of traffic.
  local remoteBuilt=best<3 and remoteCount>0 and frame%8~=0 and updateRemote(px,py,pz)
  if remoteBuilt then best=best+1 end
  if best<3 and not remoteBuilt then
    for _,t in pairs(tracks) do
      if not t.due and now>=t.revisit then
        local h=field.lookup(t.k)
        if h then
          stage(t,geometry(t,h,true))
          t.revisit=now+.055
        else releaseTrack(t) end
        break
      end
    end
  end
  distant.update(px,py,pz,carX,carY,frame,best>=3 or slow>0,leadX^2+leadY^2)
end

function M.stats()
  local ready,core=0,0
  for _,t in pairs(tiles) do
    if t.mesh then
      ready=ready+1
      if t.near then core=core+1 end
    end
  end
  return ready,builds,farLive,distant.queued(),trackCount,triangles,core
end
return M
