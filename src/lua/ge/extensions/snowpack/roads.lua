-- Snow left by earlier traffic and road maintenance. Index navigable links
-- once per map. Road geometry, tyre contacts and underbodies share the mask.
local M={}
local floor,min,max,abs,sqrt=math.floor,math.min,math.max,math.abs,math.sqrt
local cells,source={},nil
local size=12
local function key(i,j) return i*1048576+j end
local function index(a,b,link)
  local p,q=a.pos,b.pos
  if not p or not q or link.type=='private' or (link.drivability or 1)<.45 then return end
  local dx,dy=q.x-p.x,q.y-p.y
  local length=dx*dx+dy*dy
  if length<.01 or length>1500*1500 then return end
  local r1=min(18,max(1.45,a.radius or 3.2))
  local r2=min(18,max(1.45,b.radius or 3.2))
  local n=type(link.lanes)=='string' and #link.lanes or 0
  if n<1 then n=floor((r1+r2)/3.45+.5) end
  local s={x=p.x,y=p.y,z=p.z,dx=dx,dy=dy,dz=q.z-p.z,inv=1/length,
    r=r1,dr=r2-r1,lanes=max(1,min(8,n,floor((r1+r2)/2.45)))}
  local w=max(r1,r2)+2
  for i=floor((min(p.x,q.x)-w)/size),floor((max(p.x,q.x)+w)/size) do
    for j=floor((min(p.y,q.y)-w)/size),floor((max(p.y,q.y)+w)/size) do
      local k=key(i,j)
      local bucket=cells[k]
      if not bucket then bucket={} cells[k]=bucket end
      bucket[#bucket+1]=s
    end
  end
end
function M.reset() cells,source={},nil end
function M.enabled() return source~=nil end
function M.prepare(on)
  local graph=on and map and map.getMap and map.getMap()
  local nodes=graph and graph.nodes or nil
  if nodes==source then return end
  M.reset()
  if not nodes or not next(nodes) then return end
  local seen={}
  for id,a in pairs(nodes) do
    for to,link in pairs(a.links or {}) do
      local b=nodes[to]
      if b and (not seen[to] or not (b.links and b.links[id])) then index(a,b,link) end
    end
    seen[id]=true
  end
  source=nodes
end
local function smooth(v)
  v=min(1,max(0,v))
  return v*v*(3-2*v)
end
function M.profile(x,y,z,step)
  if not source then return 1,0 end
  local bucket=cells[key(floor(x/size),floor(y/size))]
  if not bucket then return 1,0 end
  local best,dist,radius,lanes=math.huge
  for i=1,#bucket do
    local s=bucket[i]
    local rx,ry=x-s.x,y-s.y
    local t=min(1,max(0,(rx*s.dx+ry*s.dy)*s.inv))
    local h=abs(z-s.z-s.dz*t)
    if h<1.6 then
      local r=s.r+t*s.dr
      local ex,ey=rx-s.dx*t,ry-s.dy*t
      local d2=ex*ex+ey*ey
      if d2<(r+1.85)^2 then
        local d=sqrt(d2)
        -- Through lanes cut across the end banks at junctions.
        local score=d-r+max(0,h-.3)*2
        if score<best then best,dist,radius,lanes=score,d,r,s.lanes end
      end
    end
  end
  if not dist then return 1,0 end
  local edge=dist-radius
  local noise=math.sin(.76*x+.51*y)*.06+math.sin(1.96*y-.39*x)*.04
  -- Keep the shoulder wide enough to resolve it even on the 80 cm
  -- background lattice. Both surface queries and contacts use this curve.
  local verge=smooth((edge+1.04+noise)/1.44)
  local lane=radius*2/lanes
  local lateral=abs((dist+radius)%lane-lane*.5)
  local rut=1-smooth((abs(lateral-min(.8,lane*.23))-.095)/.32)
  -- Subpixel lanes merge into the average compacted road at lower LOD.
  if step and step>.32 then rut=.26+(rut-.26)*(.32/step)^2 end
  local dust=(.155-.113*rut)*(1+noise)
  local bank=(1-smooth(abs(edge-.17+noise)/1.52))*(.41+noise)
  -- Linear distance through the outer metre gives the material cut an
  -- exact sub-cell position on a straight road, independent of heading.
  local grime=min(1,max(0,(1.8-edge)*.45))
  return dust+(1-dust)*verge+bank, (.46+.41*rut)*(1-verge)+grime*verge
end
return M
