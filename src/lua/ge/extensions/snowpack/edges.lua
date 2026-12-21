-- Opaque snow cut faces. Each exposed quad edge needs a vertical face,
-- including the edges INSIDE a patch along a step, pillar or broken bank.
local M={}
local min,max,abs=math.min,math.max,math.abs
M.silt='Snowpack3DRoadSlush'

-- A narrow diagonal awning can sample as a whole row of diamonds,
-- each touching the next at just one point. Count edge neighbours,
-- not the number of quads somewhere else in the block. The main
-- surface needs extra evidence of a drop to protect isolated ground.
-- Leave boundary quads alone: a neighbour may be in the next block.
function M.prune(cells,n,base)
  local removed,span=0,n+1
  for y=1,n-2 do
    for x=1,n-2 do
      local c=y*n+x+1
      if cells[c] and not (cells[c-1] or cells[c+1] or cells[c-n] or cells[c+n]) then
        local high=not base
        if base then
          local k=y*span+x+1
          local floor=min(base[k-1] or math.huge,base[k+span-1] or math.huge,
            base[k+2] or math.huge,base[k+span+2] or math.huge,
            base[k-span] or math.huge,base[k-span+1] or math.huge,
            base[k+2*span] or math.huge,base[k+2*span+1] or math.huge)
          high=min(base[k],base[k+1],base[k+span],base[k+span+1])-floor>1.75
        end
        if high then cells[c]=false removed=removed+1 end
      end
    end
  end
  return removed
end

-- A square-cut contour alternates between convex and concave corners
-- along a diagonal eave. Round both towards the actual boundary, then
-- taper its exposed upper lip. Never displace a shared tile border or
-- the moving mask between a track and its background.
local ray,dir
local function wallOffset(x,y,z,dx,dy,step,push,count)
  local norm=math.sqrt(dx*dx+dy*dy)
  if norm==0 then return push end
  if not ray then ray,dir=vec3(),vec3() end
  ray:set(x,y,z+.13)
  dir:set(dx/norm,dy/norm,0)
  local reach=step*1.52
  local hit=castRayStatic(ray,dir,reach)
  if not hit or hit<=0 or hit>=reach then return push end
  -- Keep the four corners convex even if only one ray finds a wall.
  -- A straight edge has a direction magnitude of two grid units.
  local cap=count==1 and .18 or .36
  return max(push,min(step*cap,(hit+.055)/norm))
end
function M.round(base,p,cells,n,step,x0,y0)
  local xoff,yoff
  for y=1,n-1 do
    for x=1,n-1 do
      local c=(y-1)*n+x
      local a,b,u,v=cells[c],cells[c+1],cells[c+n],cells[c+n+1]
      if (a or b or u or v) and not (a and b and u and v) then
        local k=y*(n+1)+x+1
        local z=base[k]
        a,b,u,v=a and 1 or 0,b and 1 or 0,u and 1 or 0,v and 1 or 0
        local count=a+b+u+v
        local push=step*(count==1 and -.09 or count==2 and .19 or .4)
        if not xoff then xoff,yoff={},{} end
        local dx,dy=a+u-b-v,a+b-u-v
        if x0 and step<=.81 and count<3 and p[k]>.005 then
          push=wallOffset(x0+x*step,y0+y*step,z,dx,dy,step,push,count)
        end
        xoff[k],yoff[k]=dx*push,dy*push
        local lower=min(base[k-1] or -math.huge,base[k+1] or -math.huge,
          base[k-n-1] or -math.huge,base[k+n+1] or -math.huge)
        if z-lower>.65*step then p[k]=p[k]*(count==1 and .18 or .3) end
      end
    end
  end
  return xoff,yoff
end

function M.close(pool,n)
  local part,base,draw=pool.part,pool.base,pool.draw
  local wall=pool.wall
  if not wall then
    wall={verts={},uvs={},normals={},faces={}}
    pool.wall=wall
    pool.wallIds,pool.wallEnd,pool.wallIndex={},{},{}
  end
  wall.material=part.material
  local verts,normals,uvs,faces,ids=wall.verts,wall.normals,wall.uvs,wall.faces,pool.wallIds
  local nv,nf,span=0,0,n+1
  local ends,indices=pool.wallEnd,pool.wallIndex
  for i=1,2*span do ends[i]=nil end
  local function point(x,y,z,nx,ny,nz)
    nv=nv+1
    if not verts[nv] then
      verts[nv],normals[nv],uvs[nv]={},{z=0},{}
      ids[nv]={v=nv-1,n=nv-1,u=nv-1}
    end
    local v,nor,uv=verts[nv],normals[nv],uvs[nv]
    v.x,v.y,v.z=x,y,z
    nor.x,nor.y,nor.z=nx,ny,nz
    uv.u,uv.v=(ny*x-nx*y)*0.25,-z*0.25
  end
  -- Adjacent faces with the same normal can share their vertical edge.
  -- Keep separate runs for the two horizontal sides and each column's
  -- left/right sides. A gap or corner always starts a new pair.
  local function skirt(i,j,nx,ny,deep,run)
    local p,q=part.verts[i],part.verts[j]
    if p.z<base[i] and q.z<base[j] then return end
    -- The collision ramp of stairs often floats above the visible treads.
    local lip=deep and 0.19 or math.min(0.17,0.04+math.abs(p.z-q.z)*0.75)
    -- At an LOD seam the upper few millimetres are part of the top
    -- surface. Light the lip like powder, not like a vertical dark wall.
    local top=deep and .60 or .985
    local side=deep and .8 or .17255
    local reverse=i>j
    if reverse then i,j,p,q=j,i,q,p end
    local first
    if ends[run]==i then
      first=indices[run]
      verts[first].z=min(verts[first].z,base[i]-lip)
    else
      point(p.x,p.y,p.z,nx*side,ny*side,top)
      point(p.x,p.y,base[i]-lip,nx*.96,ny*.96,.28)
      first=nv
    end
    point(q.x,q.y,q.z,nx*side,ny*side,top)
    point(q.x,q.y,base[j]-lip,nx*.96,ny*.96,.28)
    ends[run],indices[run]=j,nv
    local last=nv
    if reverse then first,last=last,first end
    local a,b,c,d=ids[first-1],ids[first],ids[last-1],ids[last]
    faces[nf+1],faces[nf+2],faces[nf+3]=a,b,d
    faces[nf+4],faces[nf+5],faces[nf+6]=a,d,c
    nf=nf+6
  end
  for y=0,n-1 do
    for x=0,n-1 do
      local cell=y*n+x+1
      if draw[cell] then
        local k=y*span+x+1
        if x==0 or not draw[cell-1] then skirt(k,k+span,-1,0,x~=0,3+2*x) end
        if y==n-1 or not draw[cell+n] then skirt(k+span,k+span+1,0,1,y~=n-1,1) end
        if x==n-1 or not draw[cell+1] then skirt(k+span+1,k+1,1,0,x~=n-1,4+2*x) end
        if y==0 or not draw[cell-n] then skirt(k+1,k,0,-1,y~=0,2) end
      end
    end
  end
  for i=#verts,nv+1,-1 do verts[i],normals[i],uvs[i]=nil,nil,nil end
  for i=#faces,nf+1,-1 do faces[i]=nil end
  if nf>0 then return wall end
end

-- A bridge above a road can carry a second shallow layer. A single
-- branch hit or a pole is deliberately too small to form a deck.
local function overpass(pool,n,step,roof,depth)
  if not roof then return end
  local src=pool.part
  local d=pool.deck
  if not d then
    local part={verts={},uvs=src.uvs,normals={},faces={}}
    d={part=part,draw={},ids={}}
    pool.deck=d
    for k=1,(n+1)^2 do
      part.verts[k]={x=0,y=0,z=0}
      part.normals[k]={x=0,y=0,z=1}
      d.ids[k]={v=k-1,n=k-1,u=k-1}
    end
  end
  local span,draw=n+1,d.draw
  local deck=d.part
  deck.material=src.material
  d.base=roof
  local count=0
  for j=0,n-1 do
    for i=0,n-1 do
      local k=j*span+i+1
      local a,b,c,e=roof[k],roof[k+1],roof[k+span],roof[k+span+1]
      local valid=a and b and c and e and max(a,b,c,e)-min(a,b,c,e)<step*.85
      draw[j*n+i+1]=valid
      if valid then count=count+1 end
    end
  end
  if count<2 or count-M.prune(draw,n)<2 then return end
  local height=min(.32,depth*.72)
  local nf,faces,ids=0,deck.faces,d.ids
  for j=0,n do
    for i=0,n do
      local k=j*span+i+1
      local p,q=src.verts[k],deck.verts[k]
      local c=j*n+i+1
      local edge=(i>0 and j>0 and not draw[c-n-1]) or (i<n and j>0 and not draw[c-n])
        or (i>0 and j<n and not draw[c-1]) or (i<n and j<n and not draw[c])
      q.x,q.y,q.z=p.x,p.y,roof[k] and roof[k]+(edge and height*.24 or height) or p.z
      if i<n and j<n and draw[c] then
        local a,b,u,v=ids[k],ids[k+span],ids[k+span+1],ids[k+1]
        faces[nf+1],faces[nf+2],faces[nf+3]=a,b,u
        faces[nf+4],faces[nf+5],faces[nf+6]=a,u,v
        nf=nf+6
      end
    end
  end
  for i=#faces,nf+1,-1 do faces[i]=nil end
  return deck,M.close(d,n)
end

-- Project the slush boundary through the triangles instead of tinting
-- whole squares. Keep the original lattice for skirts, eaves and tracks.
-- Both materials use the same cuts so a tyre can cross without a crack.
local function slush(pool,stains)
  if not stains then return end
  local p=pool.part
  local src=p.faces
  local limit=.36
  local pale,dark=false,false
  for i=1,#src do
    if stains[src[i].v+1]>limit then dark=true else pale=true end
    if pale and dark then break end
  end
  if not dark then return end
  if not pale then p.material=M.silt return end

  local split=pool.mixed
  if not split then
    local v,n,u={},{},{}
    local function part()
      return {verts=v,normals=n,uvs=u,faces={}}
    end
    split={clean=part(),road=part(),cuts={}}
    pool.mixed=split
    for k=1,#p.verts do
      v[k],n[k],u[k]=p.verts[k],p.normals[k],p.uvs[k]
    end
  end
  local clean,road=split.clean,split.road
  clean.material,road.material=p.material,M.silt
  clean.count,road.count=0,0
  local v,n,u=clean.verts,clean.normals,clean.uvs
  local base,count=#p.verts,0
  local shared={}
  local function cut(a,b)
    if b.v<a.v then a,b=b,a end
    local i,j=a.v+1,b.v+1
    if stains[i]==limit then return a end
    if stains[j]==limit then return b end
    local key=a.v*base+b.v
    if shared[key] then return shared[key] end
    local t=(limit-stains[i])/(stains[j]-stains[i])
    local r=1-t
    count=count+1
    local k=base+count
    local q=split.cuts[count]
    if not q then
      q={p={},n={},u={},id={v=k-1,n=k-1,u=k-1}}
      split.cuts[count]=q
    end
    v[k],n[k],u[k]=q.p,q.n,q.u
    local s,e=v[i],v[j]
    q.p.x,q.p.y,q.p.z=s.x*r+e.x*t,s.y*r+e.y*t,s.z*r+e.z*t
    s,e=n[i],n[j]
    local x,y,z=s.x*r+e.x*t,s.y*r+e.y*t,s.z*r+e.z*t
    local f=1/math.sqrt(max(1e-12,x*x+y*y+z*z))
    q.n.x,q.n.y,q.n.z=x*f,y*f,z*f
    q.u.u,q.u.v=u[i].u*r+u[j].u*t,u[i].v*r+u[j].v*t
    shared[key]=q.id
    return q.id
  end
  local function emit(part,a,b,c)
    if a==b or b==c or c==a then return end
    local f,i=part.faces,part.count
    f[i+1],f[i+2],f[i+3]=a,b,c
    part.count=i+3
  end
  for i=1,#src,3 do
    local a,b,c=src[i],src[i+1],src[i+2]
    local x,y,z=stains[a.v+1]>limit,stains[b.v+1]>limit,stains[c.v+1]>limit
    if x==y and y==z then
      emit(x and road or clean,a,b,c)
    else
      -- Rotate to the lone vertex without changing the front face.
      if x==y then a,b,c,x=c,a,b,z elseif x==z then a,b,c,x=b,c,a,y end
      local ab,ac=cut(a,b),cut(a,c)
      local other=x and clean or road
      emit(x and road or clean,a,ab,ac)
      emit(other,ab,b,c)
      emit(other,ab,c,ac)
    end
  end
  for k=#v,base+count+1,-1 do v[k],n[k],u[k]=nil,nil,nil end
  for k=#clean.faces,clean.count+1,-1 do clean.faces[k]=nil end
  for k=#road.faces,road.count+1,-1 do road.faces[k]=nil end
  if clean.count==0 then p.material=M.silt return end
  if road.count==0 then return end
  pool.lod[1][1]=clean
  return road
end

function M.finish(pool,n,step,stains,roof,depth)
  local parts=pool.lod[1]
  parts[1]=pool.part
  for i=#parts,2,-1 do parts[i]=nil end
  local deck,side=overpass(pool,n,step,roof,depth)
  local dark=slush(pool,stains)
  parts[#parts+1]=M.close(pool,n)
  parts[#parts+1]=dark
  parts[#parts+1]=deck
  parts[#parts+1]=side
  return pool.lod
end
return M
