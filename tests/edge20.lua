-- Issue 20. Geometry checks for the material boundary and both ways
-- a ground ray can encounter the mouth of an underpass.
package.path='src/lua/ge/extensions/?.lua;'..package.path
local abs,min=math.abs,math.min
local function close(x,y) assert(abs(x-y)<1e-6,('%g ~= %g'):format(x,y)) end
function vec3(x,y,z)
  return {x=x,y=y,z=z,set=function(p,a,b,c) p.x,p.y,p.z=a,b,c end}
end
scenetree={findClassObjects=function()return{}end}
local surface=require('snowpack/surface')
local contour=require('snowpack/contour')
local edges=require('snowpack/edges')
local roads=require('snowpack/roads')
local n=8
local part={verts={},uvs={},normals={},faces={}}
local pool={part=part,draw={},base={},lod={{part}}}
local ids,stains={},{}
for k=1,(n+1)^2 do
  local x,y=(k-1)%(n+1),(k-1)-(k-1)%(n+1)
  y=y/(n+1)
  part.verts[k]={x=x,y=y,z=.1+.12*x+.17*y}
  part.uvs[k]={u=x,v=y}
  part.normals[k]={x=0,y=0,z=1}
  ids[k]={v=k-1,n=k-1,u=k-1}
end
for y=0,n-1 do
  for x=0,n-1 do
    local k=y*(n+1)+x+1
    for _,q in ipairs({k,k+n+1,k+n+2,k,k+n+2,k+1}) do
      part.faces[#part.faces+1]=ids[q]
    end
  end
end
local cuts=0
for angle=0,175,5 do
  local nx,ny=math.cos(math.rad(angle)),math.sin(math.rad(angle))
  for _,offset in ipairs({.13,0,20,-20,-.26}) do
    local function dist(p) return nx*(p.x-4)+ny*(p.y-4)-offset end
    for k,p in ipairs(part.verts) do stains[k]=.36+dist(p)*.12 end
    part.material='snow'
    local mesh=edges.finish(pool,n,.4,stains,nil,.4)[1]
    assert(#mesh==(abs(offset)>10 and 1 or 2))
    local area=0
    for _,q in ipairs(mesh) do
      local sign=q.material==edges.silt and 1 or -1
      assert(#q.faces%3==0 and #q.faces>0)
      assert(#q.verts==#q.uvs and #q.verts==#q.normals)
      for i,f in ipairs(q.faces) do
        local a=q.verts[f.v+1]
        assert(sign*dist(a)>-1e-6,'face crossed the slush contour')
        close(q.uvs[f.u+1].u,a.x)
        close(q.uvs[f.u+1].v,a.y)
        close(a.z,.1+.12*a.x+.17*a.y)
        if f.v>=81 then close(dist(a),0) cuts=cuts+1 end
        if i%3==1 then
          local b,c=q.verts[q.faces[i+1].v+1],q.verts[q.faces[i+2].v+1]
          local cross=(b.x-a.x)*(c.y-a.y)-(b.y-a.y)*(c.x-a.x)
          assert(cross<1e-10,'inverted triangle')
          area=area-cross*.5
        end
      end
    end
    close(area,n*n)
    assert(#part.verts==81 and #part.faces==384)
  end
end
assert(cuts>1000)
-- Check the road mask itself on both sides of a two-lane road.
local graph={nodes={a={pos=vec3(-20,0,0),radius=4,links={b={lanes='+-'}}},
                    b={pos=vec3(20,0,0),radius=4,links={}}}}
map={getMap=function()return graph end}
roads.prepare(true)
for side=-1,1,2 do
  for i=0,79 do
    local y=4.2+i*.01
    local _,a=roads.profile(0,y*side,0,.8)
    local _,b=roads.profile(0,(y+.8)*side,0,.8)
    assert(abs(y+.8*(a-.36)/(a-b)-5)<.025,'road cut moved with cell phase')
  end
end
roads.reset()
surface.prepare(5)

local lip,solid,rays=.13,false,0
function castRayStatic(pt,d,len)
  rays=rays+1
  if d.z==0 then
    if solid and d.x>0 and pt.x<lip then return min(len,(lip-pt.x)/d.x) end
    return len
  end
  local h=pt.x>lip and 3.8
  local function at(z)
    local dist=(z-pt.z)/d.z
    return dist>=0 and min(dist,len) or len
  end
  return min(at(0),h and at(h) or len)
end
local function profile(y0,step,rise)
  local base,p,cells={},{},{}
  for j=0,n do
    for i=0,n do
      local k=j*(n+1)+i+1
      base[k],p[k]=surface.probe((i-4)*step,y0+j*step,.45,rise)
    end
  end
  surface.repair(base,p,cells,n,step,-4*step,y0,1)
  local before=rays
  surface.scatter(base,p,n,step,-4*step,y0,1)
  assert(rays==before)
  surface.soften(base,p,n,step)
  local polys=contour.sample(base,cells,n,step,-4*step,y0,nil,p)
  if rise>3 then
    assert(polys and rays-before<200)
    local part=contour.part({part={material='snow'}},polys,n,p,1)
    local seen=false
    for _,v in ipairs(part.verts) do
      if v.x>.01 and v.z<2 then
        if not solid then assert(v.z<.003,'vertical snow across tunnel') end
        seen=true
      end
    end
    assert(seen)
    assert(p[42]<.05+.8*step,'unsupported lip on the roof')
  else
    assert(p[42]==0 and not polys)
  end
  if not solid then
    assert(p[41]<.5*step and p[40]>p[41] and p[39]>=p[40])
  else
    assert(p[41]>.8,'snow wall retreated')
  end
  return p
end
for _,step in ipairs({.4,.8}) do
  for _,rise in ipairs({1.2,4.75}) do
    local a,b=profile(0,step,rise),profile(8*step,step,rise)
    for i=1,n+1 do close(a[72+i],b[i]) end
  end
  solid=true
  profile(0,step,4.75)
  solid=false
end
-- Adjacent embankments can sit above the usual ray origin. The
-- underside of a thick span can be far below its actual road surface.
function castRayStatic(pt,d,len)
  if d.z==0 then return len end
  local function at(z)
    local dist=(z-pt.z)/d.z
    return dist>=0 and min(dist,len) or len
  end
  if pt.x<0 then return at(5.5) end
  return min(at(0),at(3),at(6))
end
close(surface.farProbe(-10,0,.2,3,.8),5.5)
local floor,mask,_,upper=surface.probe(10,0,.2,1.15)
close(floor,0) close(mask,0) close(upper,6)
return 'PASS #20 continuous road contours, area, UVs, sheltered lips, roof taper and shared seams'
