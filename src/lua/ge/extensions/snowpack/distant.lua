-- Fixed world-space blocks are shared by the vehicle and the free camera.
-- Only change their topology where the higher resolution patch moves.
local drift=require('snowpack/powder')
local field=require('snowpack/field')
local surface=require('snowpack/surface')
local roads=require('snowpack/roads')
local edges=require('snowpack/edges')
local contour=require('snowpack/contour')
local M={}
local min,max,abs,sqrt,sin,floor=math.min,math.max,math.abs,math.sqrt,math.sin,math.floor
local block=8*field.size
local tiles,pools,queue,tracks={},{},{},{}
local disturbed={}
local head,cx,cy,ox,oy,ax,ay,az,range=1
local radius=190
local depth,material,stage,drop
local recoat,cruising=false,false
local upWorld=vec3(0,1,0)

function M.reset()
  tiles,pools,queue,tracks={},{},{},{}
  disturbed={}
  recoat,cruising=false,false
  head,cx,cy,ox,oy,ax,ay,az,range=1
end
function M.setDepth(metres)
  depth,recoat=metres,true
end
function M.start(d,m,publish,remove,metres)
  depth,material,stage,drop=d,m,publish,remove
  radius=metres or 190
end
function M.mask(fn,val)
  for _,t in pairs(tiles) do fn(t,val) end
end
function M.queued() return max(0,#queue-head+1) end

-- A saved strip of tyre or body imprints replaces whole far cells. The
-- coarse surface must never be drawn through the floor of a rut.
function M.track(tx,ty,visible)
  local k=field.key(floor(tx/8),floor(ty/8))
  local mask=tracks[k]
  if not mask and not visible then return end
  if not mask then mask={} tracks[k]=mask end
  local idx=ty%8*8+tx%8
  if (mask[idx] or false)==visible then return end
  mask[idx]=visible or nil
  if not next(mask) then tracks[k]=nil end
  if tiles[k] and tiles[k].n then disturbed[tiles[k]]=true end
end

local function scratch(n)
  if pools[n] then return pools[n] end
  local p={material=material,verts={},normals={},uvs={},faces={}}
  local s={part=p,ids={},draw={},lod={{p}}}
  for k=1,(n+1)^2 do
    p.verts[k],p.normals[k],p.uvs[k]={},{},{}
    s.ids[k]={v=k-1,n=k-1,u=k-1}
  end
  pools[n]=s
  return s
end

local function sample(t,n,pz)
  local base,powder,cells={},{},{}
  local dirt,roof=roads.enabled() and {} or nil,nil
  local k,step=0,block/n
  local lo,hi=math.huge,-math.huge
  for j=0,n do
    local y=t.y+j*step
    for i=0,n do
      k=k+1
      local x=t.x+i*step
      local dist=sqrt((x-ox)^2+(y-oy)^2)
      local h,mask,amount,upper=surface.farProbe(x,y,pz,dist,step)
      if upper then h,mask,amount,upper=surface.deck(x,y,h,mask,amount,upper,step) end
      if dirt then dirt[k]=amount or 0 end
      if upper then roof=roof or {} roof[k]=upper end
      base[k]=h
      if h then lo,hi=min(lo,h),max(hi,h) end
      powder[k]=depth*mask
    end
  end
  local misses,broken=surface.repair(base,powder,cells,n,step,t.x,t.y,depth,dirt)
  surface.scatter(base,powder,n,step,t.x,t.y,depth)
  if broken and step<=.81 then surface.soften(base,powder,n,step) end
  local walls,split
  if step>.41 and hi-lo>=.45 then
    walls,split=contour.walls(base,cells,n,step,t.x,t.y)
  end
  t.contour=(broken or walls) and contour.sample(base,cells,n,step,t.x,t.y,nil,powder,walls,split)
  t.eaves=contour.roof(roof,n,step,t.x,t.y,edges.prune)
  t.shiftX,t.shiftY=nil,nil
  if broken and not t.contour then t.shiftX,t.shiftY=edges.round(base,powder,cells,n,step,t.x,t.y) end
  t.dirt,t.roof,t.sampleDepth=dirt,roof,depth
  t.base,t.powder,t.cells,t.n,t.lastZ=base,powder,cells,n,pz
  t.flat=n==16 and misses==0 and not (broken or roof or dirt) and hi-lo<.25
end

local function render(t)
  local n=t.n
  local s=scratch(n)
  local base,P,draw=t.base,t.powder,s.draw
  local verts,normals,uvs,faces,ids=s.part.verts,s.part.normals,s.part.uvs,s.part.faces,s.ids
  local k,nf,span,step=0,0,n+1,block/n
  local tracksHere=tracks[field.key(t.bx,t.by)]
  local dx,dy,scale=t.shiftX,t.shiftY,depth/t.sampleDepth
  t.published=depth
  s.part.material=material
  disturbed[t]=nil
  s.base=base
  for j=0,n do
    local y=t.y+j*step
    for i=0,n do
      k=k+1
      local x=t.x+i*step
      local v,uv=verts[k],uvs[k]
      local h=base[k] or 0
      local f=P[k]*scale
      -- The background follows the same drifts slightly below the near
      -- layer. Rebuild only on an actual new cut, never on a grid crossing.
      f=f-min(.006,.20*f)
      if t.fade then
        local d=min(sqrt((x-ox)^2+(y-oy)^2),sqrt((x-ax)^2+(y-ay)^2))
        local r=range+4*sin(0.075*x+0.03*y)+3*sin(0.056*y-0.09*x)
        f=f*field.smooth((r-d)/max(25,range*0.34))
      end
      v.x,v.y,v.z=x,y,h+(f>0.003 and f or -0.02)
      if dx and dx[k] then v.x,v.y=x+dx[k],y+dy[k] end
      uv.u,uv.v=drift.uv(x,y)
    end
  end
  k=0
  for j=0,n do
    for i=0,n do
      k=k+1
      local p=verts[k]
      local l=i>0 and base[k-1] and abs(verts[k-1].z-p.z)<step and k-1 or k
      local r=i<n and base[k+1] and abs(verts[k+1].z-p.z)<step and k+1 or k
      local b=j>0 and base[k-span] and abs(verts[k-span].z-p.z)<step and k-span or k
      local a=j<n and base[k+span] and abs(verts[k+span].z-p.z)<step and k+span or k
      local nx=(verts[l].z-verts[r].z)/(step*max(1,r-l))
      local ny=(verts[b].z-verts[a].z)/(step*max(1,(a-b)/span))
      local iz=1/sqrt(1+nx*nx+ny*ny)
      local normal=normals[k]
      normal.x,normal.y,normal.z=nx*iz,ny*iz,iz
      if i<n and j<n then
        local c=j*n+i+1
        local ok=t.cells[c]
        if tracksHere and tracksHere[floor(j*8/n)*8+floor(i*8/n)] then ok=false end
        if ok and (p.z>base[k] or verts[k+1].z>base[k+1] or verts[k+span].z>base[k+span]
            or verts[k+span+1].z>base[k+span+1]) then
          local v,w,u,q=ids[k],ids[k+span],ids[k+span+1],ids[k+1]
          if abs(p.z-verts[k+span+1].z)>abs(verts[k+span].z-verts[k+1].z) then
            faces[nf+1],faces[nf+2],faces[nf+3]=q,v,w
            faces[nf+4],faces[nf+5],faces[nf+6]=w,u,q
          else
            faces[nf+1],faces[nf+2],faces[nf+3]=v,w,u
            faces[nf+4],faces[nf+5],faces[nf+6]=v,u,q
          end
          nf=nf+6
          draw[c]=true
        else
          draw[c]=false
        end
      end
    end
  end
  for i=#faces,nf+1,-1 do faces[i]=nil end
  if nf==0 and not t.roof and not t.contour then stage(t,nil) return end
  edges.finish(s,n,step,t.dirt,t.roof,depth)
  local data=contour.finish(s,t,n,depth,false,tracksHere)
  stage(t,data[1][1] and data or nil)
end

-- In aerial views the free camera may be nowhere near the car. Stream a
-- second set around the ground in view. Overlapping blocks are shared.
local function focus(px,py,pz)
  local position=core_camera and core_camera.getPosition or getCameraPosition
  if not position then return px,py end
  local p=position()
  if not p or (p.x-px)^2+(p.y-py)^2<16^2 then return px,py end
  local x,y=p.x,p.y
  local rotation=core_camera and core_camera.getQuat or getCameraQuat
  if rotation then
    local f=rotation()*upWorld
    if f.z < -0.15 and p.z>pz+5 then
      local dist=min(160,(pz-p.z)/f.z)
      x,y=x+f.x*dist,y+f.y*dist
    end
  end
  return x,y
end

local function plan(px,py,pz,fx,fy)
  ox,oy,ax,ay,az=px,py,fx,fy,pz
  range=radius
  local old=tiles
  recoat=false
  tiles,queue,head={},{},1
  local function include(x,y)
    local extent=range+18
    for j=floor((y-extent)/block),floor((y+extent)/block) do
      for i=floor((x-extent)/block),floor((x+extent)/block) do
        local k=field.key(i,j)
        if not tiles[k] then
          local mx,my=(i+0.5)*block,(j+0.5)*block
          local d=sqrt(min((mx-ox)^2+(my-oy)^2,(mx-ax)^2+(my-ay)^2))
          if d<extent then
            local t=old[k] or {bx=i,by=j,x=i*block,y=j*block,distant=true}
            old[k]=nil
            tiles[k]=t
            -- Defer refining a flat background already covered by the
            -- detailed moving patch. Keep relief, roofs and road masks,
            -- and never downgrade an existing high-resolution block here.
            local near=(d<29 and not (cruising and t.flat)) or (t.n==32 and d<40)
            t.want=near and 32 or (d<68 or (t.n==16 and d<82)) and 16 or 8
            local faded=d>range*0.66-24
            t.reprobe=d<30 and t.n and math.abs(pz-(t.lastZ or pz))>4
            if t.published~=depth or t.reprobe or t.n~=t.want or faded~=t.fade or (faded and abs((t.last or 0)-d)>21) then
              t.nextFade,t.dist=faded,d
              -- Refresh the outside fade after all missing blocks.
              t.priority=d+((t.n or 0)>t.want and 180 or t.n==t.want and 205 or t.n and d>30 and 110 or 0)
              if t.reprobe then t.priority=0 end
              queue[#queue+1]=t
            end
          end
        end
      end
    end
  end
  include(px,py)
  if fx~=px or fy~=py then include(fx,fy) end
  for _,t in pairs(old) do disturbed[t]=nil drop(t) end
  table.sort(queue,function(a,b) return a.priority<b.priority end)
end

function M.update(px,py,pz,tx,ty,frame,busy,leadSquared)
  if radius<=0 then return end
  -- The smoothed look-ahead tracks about 0.24 s of motion. Two
  -- thresholds keep a fluctuating frame rate from replanning every tick.
  local fast=(leadSquared or 0)>(cruising and 3.6^2 or 4.8^2)
  if fast~=cruising then cruising,ox=fast,nil end
  local changed=cx~=tx or cy~=ty or not ox
  if changed or frame%8==0 then
    local fx,fy=focus(px,py,pz)
    if not ox or (recoat and head>#queue) or (px-ox)^2+(py-oy)^2>12^2 or (fx-ax)^2+(fy-ay)^2>12^2
       or abs(pz-az)>5 then plan(px,py,pz,fx,fy) end
  end
  local budget=busy and 520 or 760
  -- At speed, repeated fade changes at the horizon can fill the queue
  -- faster than the car needs new terrain. Limit background uploads,
  -- leaving track cutouts and the car's own surface independent.
  local uploads=cruising and 2 or busy and 3 or 6
  cx,cy=tx,ty
  for t in pairs(disturbed) do
    if not t.due then
      render(t)
      budget=budget-120
    end
  end
  -- Bounded work per frame. Never cancel a visible old LOD just because
  -- a higher resolution job was queued. The near mesh has its own budget.
  local count=0
  local last=#queue
  while head<=last and count<uploads and budget>0 do
    local t=queue[head]
    if t.due then
      -- A track may be in flight on every other frame.
      -- Do not let it stall any of the independent incoming blocks.
      queue[#queue+1]=t
      head=head+1
    else
      local cost=t.want~=t.n and (t.want+1)^2 or 81
      if count>0 and cost>budget then break end
      head=head+1
      if t.want~=t.n or t.reprobe then sample(t,t.want,pz) t.reprobe=nil end
      t.fade,t.last=t.nextFade,t.dist
      render(t)
      count=count+1
      budget=budget-cost
    end
  end
end
return M
