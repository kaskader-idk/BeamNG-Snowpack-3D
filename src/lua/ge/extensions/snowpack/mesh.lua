-- Moving window of world-space, non-colliding ProceduralMeshes. Untouched
-- tiles use 8x8 quads. Tyres promote a tile to 40x40 with identical edges.
local drift = require('snowpack/powder')
local field = require('snowpack/field')
local surface = require('snowpack/surface')
local edges = require('snowpack/edges')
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
local frame, slow = 0, 0
local uploadDelay = 2
local triangles=0
local priorX,priorY,still
local depth, builds, live, material, hiddenFrames = 0, 0, 0, MAT, 0
local allocations = {}

local function ensureMaterial()
  -- The parent already supplies a PBR ground material. Sharing it keeps
  -- the outer edge close to the map's tint and specular response.
  material = scenetree.findObject('snowwx_groundSnow') and 'snowwx_groundSnow' or MAT
  if material ~= MAT then return end
  if scenetree.findObject(MAT) then return end
  local m = createObject('Material')
  local art = '/art/snowWeather/terrain/'
  local properties = {
    mapTo = MAT, version = '1.5', activeLayers = '1', doubleSided = '0',
    baseColorFactor = '1 1 1 1', metallicFactor = '0', roughnessFactor = '1',
    roughnessMap = art .. 'snowwx_mesh_r.data.png', useAnisotropic = '1',
    baseColorMap = art .. 'snowwx_v1_diffuse.color.png',
    normalMap = art .. 'snowwx_detail_nm.normal.png'
  }
  for k, v in pairs(properties) do m:setField(k, 0, v) end
  m.canSave = false
  m:registerObject(MAT)
end

local function deleteObject(name)
  local obj = scenetree.findObject(name)
  if obj then obj:delete() end
end

function M.reset(release)
  distant.reset()
  triangles=0
  priorX,priorY,still=nil,nil,0
  farLive=0
  deleteObject(GROUP)
  hiddenFrames = 0
  tiles, centreX, centreY, group, builds, live = {}, nil, nil, nil, 0, 0
  previous, pending = {}, {}
  tracks, trackCount = {}, 0
  frame, slow = 0, 0
  if release then
    deleteObject(MAT)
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
  if not t or frame<(t.confirmed or 0) then return end
  local i=floor((x-t.x)*coarse/size+.5)
  local j=floor((y-t.y)*coarse/size+.5)
  local k=j*(coarse+1)+i+1
  if not t.base[k] or abs(t.base[k]-h)>.24 or t.powder[k]<.003 then
    t.confirmed,t.retry,t.dirty,t.stamped=frame+15,frame,true,true
    t.groundHint=h
  end
end

function M.start(metres, road, range)
  M.reset(false)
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
  for j = 0, coarse do
    for i = 0, coarse do
      local x, y = t.x + i * step, t.y + j * step
      local rise = 1.15 + min(3.6, 0.37 * sqrt((px - x)^2 + (py - y)^2))
      local h,mask
      if t.groundHint then
        h,mask=surface.probe(x,y,t.groundHint,.78)
      end
      if not h then h,mask=surface.probe(x,y,pz,rise) end
      -- A steep grade can leave the far strip outside the regular probe.
      -- Only extend a failed distant ray, never a contact below the car.
      if not h and rise>3.5 then h, mask=surface.probe(x, y, pz, rise+2.5) end
      local index = j * stride + i + 1
      base[index] = h
      powder[index] = mask * depth
    end
  end
  misses = surface.repair(base,powder,cells,coarse,step,t.x,t.y,depth)
  surface.scatter(base,powder,coarse,step,t.x,t.y,depth)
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
      local thick = mix(P[a],P[b],P[c],P[d],u,v)
      local change = history and field.read(history, j*(fine/n)*(fine+1)+i*(fine/n)+1, base) or 0
      local p, tex = verts[k], uvs[k]
      p.x, p.y = x, y
      p.z = base + (thick > 0.003 and max(0.005, thick*(1+change)) or -0.015)
      tex.u,tex.v=mix(U[a],U[b],U[c],U[d],u,v),mix(V[a],V[b],V[c],V[d],u,v)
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

local function geometry(t, history, low)
  local n = history and (low and fine/2 or fine) or coarse
  local pool = scratch(n)
  local part, corners, visible, good, base = pool.part, pool.corner, pool.visible, pool.valid, pool.base
  part.material = material
  local verts, normals, faces = part.verts, part.normals, part.faces
  local side, div, step = n+1, n/coarse, size/n
  vertices(t, history, n, pool)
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
        faces[nf+1],faces[nf+2],faces[nf+3] = a,b,c
        faces[nf+4],faces[nf+5],faces[nf+6] = a,c,d
        nf = nf + 6
      end
    end
  end
  for i = #faces, nf+1, -1 do faces[i] = nil end
  if nf > 0 then
    pool.lod[1][2] = edges.close(pool,n)
    return pool.lod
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
  if viewRange==0 or not t.cut or not field.lookup(t.k) then retire(t) return end
  if trackCount>=88 then
    local oldest
    for _,q in pairs(tracks) do if not oldest or q.age<oldest.age then oldest=q end end
    releaseTrack(oldest)
  end
  tracks[t.k],t.age=t,frame
  t.revisit=t.dirty and field.now() or field.now()+.055
  trackCount=trackCount+1
end

local function move(px,py,pz)
  local cx,cy=locate(px,centreX),locate(py,centreY)
  if centreX==cx and centreY==cy then return end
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
      local near=abs(dx)<=1 and abs(dy)<=1
      if not t then
        t={tx=tx,ty=ty,x=tx*size,y=ty*size,k=k,edge=edge}
        sample(t,px,py,pz)
        fade(t)
        local h=field.lookup(k)
        local data=geometry(t,h,true)
        stage(t,data)
        if h and data then
          distant.track(tx,ty,true)
          t.cut,t.dirty=true,true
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
  local low=slow>0 and ((t.stamped and still<5) or not t.near)
  local data=geometry(t,history,low)
  if data or not t.retry then
    stage(t,data)
    local cut=data and history and true or false
    if cut~=t.cut and (cut or t.cut) then distant.track(t.tx,t.ty,cut) end
    t.cut=cut
    t.refine=low and t.near and history and frame+6 or nil
  end
  t.revisit=history and field.now()+0.035 or nil
  t.wait,t.dirty,t.stamped=0,false,false
end

function M.update(px,py,pz,dirty,dt,sim)
  if not group then return end
  if hiddenFrames>0 then
    hiddenFrames=hiddenFrames-1
    if hiddenFrames>0 then return end
    hide(false)
  end
  frame=frame+1
  local movement=priorX and (px-priorX)^2+(py-priorY)^2 or 0
  local fast=movement>.45^2
  still=movement<.006^2 and min(5,still+1) or 0
  priorX,priorY=px,py
  slow=((dt or 0)>.024 or fast) and 14 or max(0,slow-1)
  publish()
  move(px,py,pz)
  for k in pairs(dirty) do
    local t=tiles[k]
    if t then t.dirty,t.stamped=true,true end
    dirty[k]=nil
  end
  local now=field.now()
  local best,waiting=0,0
  for _,t in pairs(tiles) do
    if (t.revisit and now>=t.revisit) or (t.retry and frame>=t.retry)
        or (t.refine and frame>=t.refine) then t.dirty=true end
    if t.dirty then
      t.wait=(t.wait or 0)+1
      local d2=(t.x+size*.5-px)^2+(t.y+size*.5-py)^2
      t.priority=d2-(t.stamped and 90 or 0)-t.wait*6
      if not t.due then waiting=waiting+1 end
    end
  end
  -- Always process tyre and blade stamps before doing any background work.
  for i=1,min(waiting,slow>0 and 5 or 3) do
    local nextTile
    for _,t in pairs(tiles) do
      if t.dirty and not t.due and (not nextTile or t.priority<nextTile.priority) then nextTile=t end
    end
    if not nextTile then break end
    refresh(nextTile,px,py,pz)
    best=best+1
  end
  -- A single extra upload on slow frames is reserved for the nearest
  -- blocked contact. Do not double the work for the whole grid.
  if (dt or 0)>.04 and best<4 then
    local follow
    for _,t in pairs(tiles) do
      if t.due and t.mesh and not t.blank and not t.follow and t.near and
          t.stamped and not t.retry and field.lookup(t.k) and
          (not follow or t.priority<follow.priority) then follow=t end
    end
    if follow then refresh(follow,px,py,pz) best=best+1 end
  end
  if best<3 then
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
  distant.update(px,py,pz,centreX,centreY,frame,best>=3 or slow>0)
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
