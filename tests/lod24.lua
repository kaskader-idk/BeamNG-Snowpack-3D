-- Same vertical wall at each resolution. A metre of height over 3.2 m
-- looks like an ordinary slope unless the actual wall is located.
package.path='src/lua/ge/extensions/?.lua;'..package.path
local abs,min,max=math.abs,math.min,math.max
local nx,ny,wall,rise,rays,slope,sign
function vec3(x,y,z)
  return {x=x,y=y,z=z,set=function(p,a,b,c) p.x,p.y,p.z=a,b,c end}
end
local function ground(x,y)
  -- The left probe is still on the sign. Only the other axis sees
  -- pavement on both sides, as at the West Coast menu board.
  if sign and x>-.9 and x<.3 and abs(y)<.1 then return 1.63 end
  if slope then return .39*x end
  return x*nx+y*ny>wall and rise or 0
end
function castRayStatic(pt,d,len)
  rays=rays+1
  if d.z==0 then
    local angle=nx*d.x+ny*d.y
    if slope and d.x>0 then return min(len,(pt.z-.39*pt.x)/(.39*d.x)) end
    if not slope and angle>0 and pt.z<rise then
      local dist=(wall-nx*pt.x-ny*pt.y)/angle
      if dist>0 then return min(len,dist) end
    end
    return len
  end
  local t=(ground(pt.x,pt.y)-pt.z)/d.z
  return t>=0 and min(len,t) or len
end
scenetree={findClassObjects=function()return{}end}
local contour=require('snowpack/contour')
local surface=require('snowpack/surface')
surface.prepare(5)
local function grid(step,row)
  local base,powder,cells={},{},{}
  local n,x0,y0=8,-step*4,-step*(row or 4)
  for j=0,n do
    for i=0,n do
      local k=j*(n+1)+i+1
      base[k],powder[k]=ground(x0+i*step,y0+j*step),.35
    end
  end
  rays=0
  surface.repair(base,powder,cells,n,step,x0,y0,.35)
  if sign then
    assert(abs(base[row*(n+1)+5])<.001,'sign turned into a hill at '..step..' m, row '..row)
    for i=1,n*n do assert(cells[i],'hole below a sign') end
    return
  end
  local hits,split
  if step>.41 then hits,split=contour.walls(base,cells,n,step,x0,y0) end
  local patches=contour.sample(base,cells,n,step,x0,y0,nil,powder,hits,split)
  if slope or rise==0 then
    assert(not patches)
    for i=1,n*n do assert(cells[i],'slope torn') end
    if rise==0 then assert(rays==0,'extra rays on flat ground') end
    return
  end
  assert(patches,'wall treated as ramp, spacing '..step)
  local seen={}
  for _,p in ipairs(patches) do
    for _,q in ipairs(p) do
      assert(abs(q.h-p[1].h)<.01,'polygon crosses wall')
      if q.edge and q.h<.01 then
        assert(abs(q.x*nx+q.y*ny-wall)<.03,'foot of wall shifted')
        seen[p.cell]=true
      end
    end
  end
  for j=1,n-2 do
    for i=1,n-2 do
      local a,c=j*(n+1)+i+1,j*n+i+1
      if base[a]~=base[a+n+2] then
        assert(not cells[c] and seen[c],'missing foot or artificial ramp at '..c)
      end
    end
  end
  local before=rays
  local pool={part={material='snow'}}
  assert(contour.part(pool,patches,n,powder,1))
  assert(contour.part(pool,patches,n,powder,.5))
  assert(before==rays,'recast on redraw')
end
local count=0
for _,step in ipairs({.4,.8,1.6,3.2}) do
  for _,angle in ipairs({0,.34,.78,1.14,math.pi/2}) do
    nx,ny=math.cos(angle),math.sin(angle)
    wall=.173
    for _,h in ipairs({.62,1.35,2.4}) do
      rise=h
      grid(step)
      count=count+1
    end
  end
  rise=0 grid(step)
  slope,rise=true,1 grid(step) slope=false
end
sign,rise=true,0
for _,step in ipairs({1.6,3.2}) do
  for _,row in ipairs({0,4,8}) do grid(step,row) end
end
return 'PASS '..count..' wall grids from 0.4 to 3.2 m, isolated signs and tile boundaries, preserved grade, flat ray budget, cached wall cuts'
