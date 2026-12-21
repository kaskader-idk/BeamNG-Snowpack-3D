-- Clip a broken ground cell separately on each side of the discontinuity.
-- Sample cut points once per static tile, not when a tyre changes its depth.
local M={}
local field=require('snowpack/field')
local powder=require('snowpack/powder')
local abs,min,max=math.abs,math.min,math.max
local from,dir=vec3(),vec3()

-- Find the last piece of deck under this edge. A horizontal return takes
-- priority at a wall, where the deck may continue right through the wall.
local function endpoint(a,b,step,upper,wallOnly)
  local dx,dy=b.x-a.x,b.y-a.y
  local h=a.h
  local reach=0
  local wall=false
  if not upper then
    from:set(a.x,a.y,h+.27)
    dir:set(dx/step,dy/step,0)
    local d=castRayStatic(from,dir,step)
    if d and d>0 and d<step then
      reach=min(.995,(d+.025)/step)
      wall=true
    end
  end
  if wallOnly and not wall then return end
  local z=h
  if not wall then
    local low,high=0,1
    local tol=min(.52,step*.56)
    dir:set(0,0,-1)
    for i=1,4 do
      local m=(low+high)*.5
      from:set(a.x+dx*m,a.y+dy*m,h+tol)
      local dist=castRayStatic(from,dir,2*tol)
      if dist and dist>=0 and dist<2*tol then
        low,z=m,h+tol-dist
      else high=m end
    end
    reach=low+.03125
  end
  local x,y=a.x+dx*reach,a.y+dy*reach
  local u,v=powder.uv(x,y)
  -- The low ray can continue all the way underneath an elevated
  -- surface. A tunnel entrance is open, unlike a building facade.
  local portal=false
  if not wall and not upper and reach>.96 and b.h and b.h-z>1.75 then
    from:set(b.x,b.y,z+.27)
    local d=castRayStatic(from,dir,.54)
    portal=d and d>=0 and d<.54
  end
  return {x=x,y=y,h=z,u=u,v=v,k=a.k,edge=true,wall=wall,portal=portal,
    lip=not wall and (upper or not b.h or b.h<h)}
end

-- Coarse grids can accept a metre-high wall as a driveable slope.
-- Two horizontal hits at the same distance distinguish a vertical
-- face from a grade. Reuse the measured edge for both sides of the cut.
-- This only runs once per terrain sample, never on a rut upload.
function M.walls(base,cells,n,step,x0,y0)
  local hits
  local stride=n+1
  local function face(x,y,z,dx,dy)
    dir:set(dx,dy,0)
    from:set(x,y,z+.16)
    local d=castRayStatic(from,dir,step)
    if not d or d<=0 or d>=step then return end
    from:set(x,y,z+.40)
    local second=castRayStatic(from,dir,step)
    if second and second>0 and second<step and abs(d-second)<=.06 then return d end
  end
  local function check(a,b,x,y,dx,dy)
    local z,h=base[a],base[b]
    if not z or not h or abs(z-h)<.45 or (step<=.81 and abs(z-h)>=step*1.12) then return end
    if h<z then
      x,y,dx,dy,z,h,a,b=x+dx*step,y+dy*step,-dx,-dy,h,z,b,a
    end
    -- At a bridge approach the outer bank may slope below a railing.
    -- A ray from below misses it, so also check from the deck side.
    local d=face(x,y,z,dx,dy)
    if not d and step<=.81 then
      local rail=face(x+dx*step,y+dy*step,h+.11,-dx,-dy)
      if rail then
        d=step-rail
        hits=hits or {}
        hits.rails=hits.rails or {}
        hits.rails[b*4096+a],hits.rails[a*4096+b]=true,true
      end
    end
    if not d then return end
    hits=hits or {}
    hits[a*4096+b]=min(.995,(d+.025)/step)
    hits[b*4096+a]=min(.995,(step-d+.025)/step)
  end
  for j=0,n do
    for i=0,n do
      local k,x,y=j*stride+i+1,x0+i*step,y0+j*step
      if i<n then check(k,k+1,x,y,1,0) end
      if j<n then check(k,k+stride,x,y,0,1) end
    end
  end
  if not hits then return end
  -- A single hit (e.g. a pole) cannot divide a quad into two surfaces.
  local split={}
  local function steep(a,b)
    return not hits[a*4096+b] and abs(base[a]-base[b])>=step*.91
  end
  for j=0,n-1 do
    for i=0,n-1 do
      local a,c=j*stride+i+1,j*n+i+1
      local b,d=a+1,a+stride
      local count=(hits[a*4096+b] and 1 or 0)+(hits[a*4096+d] and 1 or 0)
        +(hits[b*4096+d+1] and 1 or 0)+(hits[d*4096+d+1] and 1 or 0)
      local rails=hits.rails
      if count==1 and rails and cells[c] and (rails[a*4096+b] or rails[a*4096+d]
          or rails[b*4096+d+1] or rails[d*4096+d+1]) then
        -- The other edge can already exceed the contour link limit.
        if steep(a,b) or steep(a,d) or steep(b,d+1) or steep(d,d+1) then count=2 end
      end
      if count>=2 then split[c]=true cells[c]=false end
    end
  end
  if next(split) then return hits,split end
end

function M.sample(base,cells,n,step,x0,y0,upper,depths,walls,split)
  if step>.81 and not walls then return end
  local points,cuts,patches={},{},{}
  local limits
  local function taper(a,b,edge)
    -- Only touch a shared edge along its own axis. Both tiles have
    -- those samples, but only one knows what lies across the edge.
    local inc=a.k-b.k
    local pos=abs(inc)==1 and (a.k-1)%(n+1) or math.floor((a.k-1)/(n+1))
    local distance=abs(a.x-edge.x)+abs(a.y-edge.y)
    for r=0,2 do
      local k=a.k+r*inc
      if pos<=0 or pos>=n or not base[k] or abs(base[k]-a.h)>(r+1)*step*.55 then break end
      limits=limits or {}
      -- A short exposed shelf cannot support the same snow column
      -- as a wide ledge. Limit the slope back from the measured edge.
      local cap=.045+.80*(distance+r*step)
      if edge.portal then cap=min((.47+.80*r)*step,depths[k]*(r==0 and .48 or r==1 and .80 or 1)) end
      limits[k]=min(limits[k] or depths[k],cap)
      pos=pos+(inc>0 and 1 or -1)
    end
  end
  local function at(k)
    if not points[k] then
      local x=x0+(k-1)%(n+1)*step
      local y=y0+math.floor((k-1)/(n+1))*step
      local u,v=powder.uv(x,y)
      points[k]={x=x,y=y,h=base[k],k=k,u=u,v=v}
    end
    return points[k]
  end
  local function cut(a,b,wallOnly)
    local key=a.k*4096+b.k
    if not cuts[key] then
      local reach=walls and walls[key]
      if reach then
        local x,y=a.x+(b.x-a.x)*reach,a.y+(b.y-a.y)*reach
        local u,v=powder.uv(x,y)
        local lip=a.h>b.h and not (walls.rails and walls.rails[key])
        cuts[key]={x=x,y=y,h=a.h,u=u,v=v,k=a.k,edge=true,wall=true,lip=lip}
      else
        cuts[key]=endpoint(a,b,step,upper,wallOnly)
        if not cuts[key] then return end
      end
      if depths and (cuts[key].portal or cuts[key].lip) then taper(a,b,cuts[key]) end
    end
    return cuts[key]
  end
  local function linked(a,b)
    return a.h and b.h and abs(a.h-b.h)<step*.91 and not (walls and walls[a.k*4096+b.k])
  end
  local function attached(k)
    local x,y=(k-1)%(n+1),math.floor((k-1)/(n+1))
    local c=y*n+x+1
    return x>0 and y>0 and cells[c-n-1] or x<n and y>0 and cells[c-n]
        or x>0 and y<n and cells[c-1] or x<n and y<n and cells[c]
  end
  local q={}
  for y=0,n-1 do
    for x=0,n-1 do
      local c=y*n+x+1
      if not cells[c] and (step<=.81 or split[c]) then
        local k=y*(n+1)+x+1
        if base[k] or base[k+1] or base[k+n+1] or base[k+n+2] then
          q[1],q[2],q[3],q[4]=at(k),at(k+n+1),at(k+n+2),at(k+1)
          for i=1,4 do
            local a,prev=q[i],q[(i+2)%4+1]
            if a.h and not linked(a,prev) then
              local j=i
              local active=attached(a.k)
              while j<i+3 and linked(q[(j-1)%4+1],q[j%4+1]) do
                j=j+1
                active=active or attached(q[(j-1)%4+1].k)
              end
              -- The supporting quad for a single deck corner can be in
              -- the next tile. Keep a low corner bracketed by a wall.
              if not active and not upper and (x==0 or y==0 or x==n-1 or y==n-1) then
                local after=q[j%4+1]
                active=(prev.h and prev.h>a.h) or (after.h and after.h>a.h)
                -- A coarse cell can span the whole parapet and land
                -- below the bridge. Require a real wall in that case.
                if not active and j<i+3 then
                  active=cut(a,prev).wall or cut(q[(j-1)%4+1],after).wall
                end
              end
              -- Omit isolated poles and pruned rooftop diamonds.
              if active and j<i+3 then
                local b=q[(j-1)%4+1]
                local poly={cut(a,prev),cell=c}
                for r=i,j do poly[#poly+1]=q[(r-1)%4+1] end
                poly[#poly+1]=cut(b,q[j%4+1])
                patches[#patches+1]=poly
              elseif active and j==i+3 and not upper then
                -- A diagonal rail can leave only one steep grid edge.
                -- Walking the other three edges returns to the start.
                -- Retain the deck corner if both rays meet the rail,
                -- without filling the whole cell over the embankment.
                local k=a.h>prev.h and i or (i+2)%4+1
                local v=q[k]
                local left=cut(v,q[(k+2)%4+1],true)
                if left and left.wall then
                  local right=cut(v,q[k%4+1],true)
                  if right and right.wall then patches[#patches+1]={left,v,right,cell=c} end
                end
              end
            end
          end
        end
      end
    end
  end
  if limits then for k,v in pairs(limits) do depths[k]=v end end
  if #patches>0 then return patches end
end

function M.roof(roof,n,step,x0,y0,prune)
  if not roof or step>.81 then return end
  local cells,count={},0
  for j=0,n-1 do
    for i=0,n-1 do
      local k=j*(n+1)+i+1
      local a,b,c,d=roof[k],roof[k+1],roof[k+n+1],roof[k+n+2]
      if a and b and c and d and max(a,b,c,d)-min(a,b,c,d)<step*.85 then
        cells[j*n+i+1]=true
        count=count+1
      end
    end
  end
  if count>=2 and count<n*n and count-prune(cells,n)>=2 then
    return M.sample(roof,cells,n,step,x0,y0,true)
  end
end

-- Extra parts use independent, reusable vertices. The only new vertical
-- face runs from the last intersection back to the first one.
function M.part(pool,patches,n,heights,factor,history,tracks,upper)
  if not patches then return end
  local name=upper and 'deckLips' or 'groundLips'
  local part=pool[name]
  if not part then
    part={verts={},uvs={},normals={},faces={}}
    pool[name]=part
  end
  part.material=pool.part.material
  local verts,normals,uvs,faces=part.verts,part.normals,part.uvs,part.faces
  local detail=not upper and pool.part.verts and math.sqrt(#pool.part.verts)-1
  local nv,nf=0,0
  local function point(p,z,nx,ny,nz)
    nv=nv+1
    if not verts[nv] then verts[nv],normals[nv],uvs[nv]={},{},{} end
    local v,nor,uv=verts[nv],normals[nv],uvs[nv]
    v.x,v.y,v.z=p.x,p.y,z
    nor.x,nor.y,nor.z=nx,ny,nz
    uv.u,uv.v=p.u,p.v+(nz<.5 and (z-p.h)*.21 or 0)
  end
  local function index(i)
    nf=nf+1
    local id=faces[nf]
    if not id then id={} faces[nf]=id end
    id.v,id.u,id.n=i,i,i
  end
  for _,poly in ipairs(patches) do
    local c=poly.cell-1
    local masked=tracks and tracks[math.floor(math.floor(c/n)*8/n)*8+math.floor(c%n*8/n)]
    if not masked then
      local first=nv
      local show=false
      for _,p in ipairs(poly) do
        local thickness=upper and factor*.24 or heights[p.k]*factor
        if not upper and pool.ids then thickness=thickness-min(.006,.2*thickness) end
        if thickness>.003 then
          show=true
          if history then thickness=thickness*(1+field.displacement(p.x,p.y,p.h)) end
          if p.lip then thickness=min(.045,thickness*.25) end
        end
        local z=p.h+(not p.portal and thickness>.003 and max(.005,thickness) or -.015)
        if detail then
          local k=1+((p.k-1)%(n+1)+math.floor((p.k-1)/(n+1))*(detail+1))*(detail/n)
          local nor=pool.part.normals[k]
          if not p.edge then z=pool.part.verts[k].z end
          point(p,z,nor.x,nor.y,nor.z)
        else point(p,z,0,0,1) end
      end
      if show then
        for j=first+1,nv-2 do index(first) index(j) index(j+1) end
        local a,b=poly[#poly],poly[1]
        if not (a.portal and b.portal) then
          local dx,dy=b.x-a.x,b.y-a.y
          local f=.92/math.sqrt(dx*dx+dy*dy)
          local k=nv
          point(a,verts[k].z,-dy*f,dx*f,.392)
          point(a,a.h-.065,-dy*f,dx*f,.392)
          point(b,verts[first+1].z,-dy*f,dx*f,.392)
          point(b,b.h-.065,-dy*f,dx*f,.392)
          index(k) index(k+1) index(k+3)
          index(k) index(k+3) index(k+2)
        end
      else nv=first end
    end
  end
  for j=#verts,nv+1,-1 do verts[j],uvs[j],normals[j]=nil,nil,nil end
  for j=#faces,nf+1,-1 do faces[j]=nil end
  if nf>0 then return part end
end
function M.finish(pool,t,n,depth,history,tracks)
  local parts=pool.lod[1]
  -- Under a wide tunnel the only drawable geometry can be the top
  -- deck. BeamNG must not receive an empty ground part before it.
  if parts[1] and #parts[1].faces==0 then table.remove(parts,1) end
  if t.contour then
    parts[#parts+1]=M.part(pool,t.contour,n,t.scale or t.powder,depth/t.sampleDepth,history,tracks)
  end
  if t.eaves then
    parts[#parts+1]=M.part(pool,t.eaves,n,nil,min(.32,depth*.72),false,tracks,true)
  end
  return pool.lod
end
return M
