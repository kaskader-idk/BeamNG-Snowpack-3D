-- Opaque snow cut faces. Each exposed quad edge needs a vertical face,
-- including the edges INSIDE a patch along a step, pillar or broken bank.
local M={}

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
return M
