-- Analytic bridge and building edges. All distances in metres.
package.path='src/lua/ge/extensions/?.lua;'..package.path
local abs,min,max=math.abs,math.min,math.max
local railX,railY,railD
local roof,floor,rays,wall=nil,nil,0,nil
function vec3(x,y,z)
  return {x=x,y=y,z=z,set=function(p,a,b,c) p.x,p.y,p.z=a,b,c end}
end
function castRayStatic(pt,d,len)
  rays=rays+1
  if d.z==0 then
    if railX and (d.x*railX+d.y*railY)>0 then
      local distance=(railD-pt.x*railX-pt.y*railY)/(d.x*railX+d.y*railY)
      if distance>0 and pt.z>.17 and pt.z<.75 then return min(len,distance) end
    end
    if wall and d.x>0 and pt.x<wall then return min(len,(wall-pt.x)/d.x) end
    return len
  end
  local function at(z)
    if not z then return len end
    local dist=(z-pt.z)/d.z
    return dist>=0 and min(dist,len) or len
  end
  return min(at(floor(pt.x,pt.y)),at(roof and roof(pt.x,pt.y)))
end
scenetree={findClassObjects=function()return{}end}
local contour=require("snowpack/contour")
local surface=require("snowpack/surface")
local edges=require("snowpack/edges")
surface.prepare(5)
floor=function()return 0 end
for _,angle in ipairs({0,math.pi/4,math.pi/2}) do
  local nx,ny=math.cos(angle),math.sin(angle)
  roof=function(x,y)if abs(x*nx+y*ny)<2.78 then return 4.5 end end
  for _,offset in ipairs({0,1.3,2.4}) do
    local x,y=offset*nx,offset*ny
    local h,m,_,upper=surface.farProbe(x,y,.5,8,.4)
    assert(h==0 and m>0 and m<.8 and abs(upper-4.5)<.001,'dry span '..angle..'/'..offset)
    local z,t=surface.contact(x,y,0)
    assert(z==h and t==m)
  end
end
roof=function(x,y) if x<=0 and y<=0 then return 4 end end
assert(not surface.contact(-.2,-.2,0))
roof=nil
local n,step=8,.4
local function sample(x0,y0)
  local base,layer,cells={},{},{}
  for y=0,n do
    for x=0,n do
      local k=y*(n+1)+x+1
      base[k],layer[k]=floor(x0+x*step,y0+y*step),.45
    end
  end
  surface.repair(base,layer,cells,n,step,x0,y0,.45)
  return contour.sample(base,cells,n,step,x0,y0),layer,cells,base
end
local p={part={material="snow"}}
local function verify(part)
  assert(#part.verts==#part.normals and #part.verts==#part.uvs)
  local count=0
  for i=1,#part.faces,3 do
    local a,b,c=part.verts[part.faces[i].v+1],part.verts[part.faces[i+1].v+1],part.verts[part.faces[i+2].v+1]
    local area=(b.x-a.x)*(c.y-a.y)-(b.y-a.y)*(c.x-a.x)
    assert(area<1e-8,'inverted top')
    if area<0 then count=count+1 end
    assert(max(a.z,b.z,c.z)-min(a.z,b.z,c.z)<1.1,'triangle across storeys')
  end
  return count
end
local cuts=0
for angle=0,175,5 do
  local nx,ny=math.cos(math.rad(angle)),math.sin(math.rad(angle))
  for _,shift in ipairs({.019,.15,.23,.37}) do
    floor=function(x,y) return nx*x+ny*y<shift and 3 or 0 end
    local polygons,layer=sample(-1.6,-1.6)
    assert(polygons)
    for _,q in ipairs(polygons) do
      for i=1,#q,#q-1 do
        assert(abs(nx*q[i].x+ny*q[i].y-shift)<.014,'edge projection')
        cuts=cuts+1
      end
    end
    local before=rays
    local count=verify(contour.part(p,polygons,n,layer,1))
    assert(count>0 and verify(contour.part(p,polygons,n,layer,.5))==count)
    assert(before==rays,'recomputed static cuts')
  end
end
wall=.28
floor=function(x,y) if x<=wall then return 0 end end
local polys,l=sample(-1.6,-1.6)
local q=contour.part(p,polys,n,l,1)
verify(q)
for _,v in ipairs(q.verts) do assert(v.x<=wall+.026 and v.z<.46) end
local mask={}
for k=0,63 do mask[k]=true end
assert(not contour.part(p,polys,n,l,1,nil,mask))
assert(contour.part(p,polys,n,l,1))
-- Road through the bridge rail in 10-cm cross sections. Sweep all block
-- offsets and verify deck coverage up to 3 cm from the wall.
wall=nil
local function inside(poly,x,y)
  local prev=poly[#poly]
  for _,p in ipairs(poly) do
    if (p.x-prev.x)*(y-prev.y)-(p.y-prev.y)*(x-prev.x)>1e-8 then return false end
    prev=p
  end
  return true
end
local hits,misses,worst=0,0,0
local covered=0
for _,size in ipairs({.4,.8}) do
  step=size
  n=math.floor(3.2/step+.5)
  hits,misses,worst=0,0,0
  for angle=0,90,5 do
    railX,railY=math.cos(math.rad(angle)),math.sin(math.rad(angle))
    for d=-10,10 do
      railD=d*.1+.003
      floor=function(x,y)
        local u=x*railX+y*railY-railD
        if u<-.19 then return 0 elseif u<0 then return .17 elseif u<.4 then return .75 else return -3.4 end
      end
      local polys,l,cells,base=sample(-1.6,-1.6)
      for t=-39,39 do
        for _,inset in ipairs({.03,.14,.24,.31}) do
          local x,y=(railD-inset)*railX-t*.04*railY,(railD-inset)*railY+t*.04*railX
          if abs(x)<1.6 and abs(y)<1.6 then
            local j,i=math.floor((1.6+y)/step),math.floor((1.6+x)/step)
            local cell=j*n+i+1
            local valid=cells[cell] and base[j*(n+1)+i+1]>-.3
            for _,poly in ipairs(polys or {}) do
              if poly.cell==cell and poly[2].h>-.3 and inside(poly,x,y) then valid=true break end
            end
            if valid then hits=hits+1
            else
              misses=misses+1 worst=max(inset,worst)
            end
          end
        end
      end
    end
  end
  assert(misses==0 and hits>120000,misses..' gaps, up to '..worst..' metres in from rail at '..step..' m')
  covered=covered+hits
end
-- #8: at a bridge approach the outer bank is close enough to be
-- interpolated with the road. XY coverage alone cannot tell whether
-- the snow has been buried under the raised kerb.
local approaches=0
for _,size in ipairs({.4,.8}) do
  step,n=size,8
  for _,normal in ipairs({{1,0},{-1,0},{0,1},{0,-1}}) do
    railX,railY,railD=normal[1],normal[2],-.085
    for _,solid in ipairs({true,false}) do
      floor=function(x,y)
        local u=x*railX+y*railY-railD
        if u<-.19 then return 0 end
        if u<0 then return .16 end
        if u<.27 then return .75 end
        return -.29
      end
      roof=solid and function(x,y)
        local u=x*railX+y*railY-railD
        if u>=0 and u<.27 then return .16 end
      end
      local _,_,valid,h=sample(-4*step,-4*step)
      local insideCell=37-(railX==1 and 1 or 0)-(railY==1 and 8 or 0)
      assert(valid[insideCell] and h[41]>.15 and h[41]<.17,'buried kerb at '..step..' m: '..h[41])
      local inset=.03
      local w=(inset-railD)/step
      local snow=h[41]*(1-w)+h[41-railX-railY*9]*w+.21
      assert(snow>.16 and snow<.4,'snow above kerb')
      approaches=approaches+1
    end
  end
end
-- East Coast after changing maps. Some rays hit a girder under the
-- terrain, others hit the parapet and interpolate to the low bank.
do
  local function rebuild(sceneOffset,terrainOffset,isolated)
    local function grade(pt)
      if pt.y~=0 or pt.x<-.81 or pt.x>.01 then return -1e6 end
      return (pt.x<0 and 26.706 or 26.673)+terrainOffset
    end
    core_terrain={getTerrain=function() return {getHeight=function(_,pt) return grade(pt) end} end}
    be={getSurfaceHeightBelow=function(_,pt) return grade(pt)+sceneOffset end}
    surface.prepare(5)
    local h,depth,cells={},{},{}
    for k=1,25 do h[k],depth[k]=26.66,.21 end
    h[7],h[8],h[17],h[18]=26.773,26.748,26.600,26.662
    h[12],h[13],h[14],h[15]=26.304,26.930,26.496,25.955
    if isolated then h[7],h[13]=26.6,27.75 end
    railX,roof=nil,nil
    floor=function() return 22 end
    surface.repair(h,depth,cells,4,.8,-1.6,-1.6,.21)
    return h[12],h[13]
  end
  local road,edge=rebuild(0,0)
  assert(road==26.706 and edge==26.673,'buried approach after level change')
  assert(rebuild(-.4,0)==26.304,'terrain without a matching scene surface')
  assert(rebuild(0,3)==26.304,'raised the lane through a bridge')
  local isolated=rebuild(0,.23,true)
  assert(isolated==26.304,'unsupported terrain bump '..isolated)
  core_terrain,be=nil,nil
  surface.prepare(5)
end
-- A diagonal parapet crosses a sloping approach. The high corner (0,0)
-- is connected to its low neighbour via three individually gentle edges.
-- Trace both walls from the deck, never span the outside bank.
do
  local h,depth,cells={},{},{}
  for i=1,25 do h[i],depth[i]=0,.21 end
  for i=1,16 do cells[i]=true end
  h[8],h[9],h[14],h[19]=.268,-.166,-.741,.154
  cells[7]=false
  railX,railY,railD=.83,-.55,.15*.83
  floor=function() return 0 end
  roof=nil
  local hits,split=contour.walls(h,cells,4,.8,-1.6,-1.6)
  assert(split and split[11] and not cells[11],'approach slopes through the railing')
  local polys=contour.sample(h,cells,4,.8,-1.6,-1.6,nil,depth,hits,split)
  local corner,deck=false,false
  for _,poly in ipairs(polys) do
    if poly.cell==7 and inside(poly,.04,-.04) then
      assert(#poly==3 and not inside(poly,.6,-.6),'filled beyond the parapet')
      corner=true
    end
    if poly.cell==11 and inside(poly,.1,.04) then
      for _,v in ipairs(poly) do
        assert(v.h>=0,'joined deck to the bank')
        if v.edge and v.k==13 and v.wall and not v.lip then deck=true end
      end
    end
  end
  assert(corner and deck,'gap at the end of the rail')
  local before=rays
  assert(contour.part(p,polys,4,depth,1))
  assert(contour.part(p,polys,4,depth,.7) and rays==before,'repeated rail casts')
end
-- Adjacent tiles must agree on every exterior vertex after smoothing.
local height,depth={},{}
for i=1,25 do height[i],depth[i]=0,.2 end
height[8],height[13],height[18]=1,.14,1
surface.soften(height,depth,4,.4)
assert(depth[13]<.2)
for i=1,25 do
  if i<=5 or i>20 or i%5==1 or i%5==0 then assert(depth[i]==.2) end
end
return 'PASS '..cuts..' projected edges; masked tiles, wall, overpass, cabin, stable topology; '..covered..' deck samples covered; '..approaches..' raised kerbs'
