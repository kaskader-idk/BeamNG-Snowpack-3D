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
    pool.wallIds={}
  end
  wall.material=part.material
  local verts,normals,uvs,faces,ids=wall.verts,wall.normals,wall.uvs,wall.faces,pool.wallIds
  local nv,nf,span=0,0,n+1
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
  local function skirt(i,j,nx,ny,deep)
    local p,q=part.verts[i],part.verts[j]
    if p.z<base[i] and q.z<base[j] then return end
    -- The collision ramp of stairs often floats above the visible treads.
    local lip=deep and 0.19 or math.min(0.17,0.04+math.abs(p.z-q.z)*0.75)
    -- At an LOD seam the upper few millimetres are part of the top
    -- surface. Light the lip like powder, not like a vertical dark wall.
    local top=deep and .60 or .985
    local side=deep and .8 or .17255
    point(p.x,p.y,p.z,nx*side,ny*side,top)
    point(p.x,p.y,base[i]-lip,nx*.96,ny*.96,.28)
    point(q.x,q.y,q.z,nx*side,ny*side,top)
    point(q.x,q.y,base[j]-lip,nx*.96,ny*.96,.28)
    local a,b,c,d=ids[nv-3],ids[nv-2],ids[nv-1],ids[nv]
    faces[nf+1],faces[nf+2],faces[nf+3]=a,b,d
    faces[nf+4],faces[nf+5],faces[nf+6]=a,d,c
    nf=nf+6
  end
  for y=0,n-1 do
    for x=0,n-1 do
      local cell=y*n+x+1
      if draw[cell] then
        local k=y*span+x+1
        if x==0 or not draw[cell-1] then skirt(k,k+span,-1,0,x~=0) end
        if y==n-1 or not draw[cell+n] then skirt(k+span,k+span+1,0,1,y~=n-1) end
        if x==n-1 or not draw[cell+1] then skirt(k+span+1,k+1,1,0,x~=n-1) end
        if y==0 or not draw[cell-n] then skirt(k+1,k,0,-1,y~=0) end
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

-- Partition existing faces. No second co-planar surface, UV reset or
-- extra pass for tiles with only one material.
local function slush(pool,n,stains)
  if not stains then return end
  local p=pool.part
  local q=pool.mixed
  if not q then
    q={material=M.silt,verts=p.verts,uvs=p.uvs,normals=p.normals,faces={}}
    pool.mixed=q
  end
  local src,dst=p.faces,q.faces
  local pale,dark=0,0
  for i=1,#src,6 do
    local k=src[i].v+1
    -- One subtle tint across the whole maintained road. Thresholding
    -- individual ruts aliases into a saw-tooth pattern at distance.
    local dim=stains[k]+stains[k+1]+stains[k+n+1]+stains[k+n+2]>.48
    local faces,size=dim and dst or src,dim and dark or pale
    for j=0,5 do faces[size+j+1]=src[i+j] end
    if dim then dark=dark+6 else pale=pale+6 end
  end
  if dark==0 then return end
  if pale==0 then p.material=M.silt return end
  for i=#src,pale+1,-1 do src[i]=nil end
  for i=#dst,dark+1,-1 do dst[i]=nil end
  return q
end

function M.finish(pool,n,step,stains,roof,depth)
  local parts=pool.lod[1]
  for i=#parts,2,-1 do parts[i]=nil end
  local deck,side=overpass(pool,n,step,roof,depth)
  local dark=slush(pool,n,stains)
  parts[#parts+1]=M.close(pool,n)
  parts[#parts+1]=dark
  parts[#parts+1]=deck
  parts[#parts+1]=side
  return pool.lod
end
return M
