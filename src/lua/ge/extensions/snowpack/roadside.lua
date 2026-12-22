-- #26. Plan each road once, independently of camera position, tile order
-- and traffic direction. BeamNG can store links on just one endpoint.
local M={}
local sqrt,min,max,floor=math.sqrt,math.min,math.max,math.floor
local spacing=20
-- Automation's mountain roads use 0.30 and 0.50, below the paved-road cutoff.
local minDrive=.25
local function key(i,j) return i*1048576+j end

-- Some city.sites.json districts have only a localization key. Test all
-- overlapping polygons, since a POI may outrank the town around it.
local district={oceancrest=true,chinatown=true,villapace=true}
local function builtUp(zone)
  local c=zone.customFields or {}
  local t,v=c.tags or {},c.values or {}
  if t.urban or t.residential or t.track or t.commercial then return true end
  local kind=v.trafficType
  if kind=='residential' or kind=='commercial' or kind=='racetrack' then return true end
  local group=tostring(v.vehicleGroup or ''):lower()
  local limit=tonumber(v.speedLimit)
  if group:find('town') or group:find('city') or (limit and limit>0 and limit<=16.8) then return true end
  local name=(zone.name or ''):lower():match('[^.]+$') or ''
  return district[name] or name:match('_belasco$') or name:match('^horizon_estates')
      or name:match('%f[%a]town%f[%A]') or name:match('%f[%a]village%f[%A]') or name:match('%f[%a]city%f[%A]')
end

local function junctions(graph)
  local cells={}
  for _,v in pairs(graph) do
    if v.degree>=3 then
      local k=key(floor(v.x/100),floor(v.y/100))
      local b=cells[k] or {}
      cells[k]=b
      b[#b+1]=v
    end
  end
  return cells
end

local function clear(cells,x,y,z,r)
  local count=0
  local i,j=floor(x/100),floor(y/100)
  for a=i-1,i+1 do
    for b=j-1,j+1 do
      local list=cells[key(a,b)]
      if list then
        for n=1,#list do
          local v=list[n]
          local d=(x-v.x)^2+(y-v.y)^2
          if d<=100*100 and math.abs(z-v.z)<8 then
            if d<(max(r,v.r)+4)^2 then return false end
            count=count+1
            if count>=5 then return false end
          end
        end
      end
    end
  end
  return true
end

local function other(e,v) return e.a==v and e.b or e.a end
-- Continue through a side road only when the two directions agree on
-- their straightest continuation. A fork starts independent rows.
local function nextEdge(v,e)
  if #v==2 then return v[1]==e and v[2] or v[1] end
  if #v<2 then return end
  local u=other(e,v)
  local best,score=nil,.68
  for i=1,#v do
    local f=v[i]
    if f~=e then
      local w=other(f,v)
      local dot=((v.x-u.x)*(w.x-v.x)+(v.y-u.y)*(w.y-v.y))/(e.len*f.len)
      if dot>score then best,score=f,dot
      elseif dot==score then best=nil end
    end
  end
  return best
end
local function onward(v,e)
  local f=nextEdge(v,e)
  if f and nextEdge(v,f)==e then return f end
end

local function vertex(n)
  local p=n.pos
  return {x=p.x,y=p.y,z=p.z,r=n.radius or 3.2,degree=0}
end

local function earlier(a,b)
  return a.x<b.x or a.x==b.x and (a.y<b.y or a.y==b.y and a.z<b.z)
end
local function priority(a,b)
  if a.length~=b.length then return a.length>b.length end
  if a.start~=b.start then return earlier(a.start,b.start) end
  return earlier(a.last,b.last)
end

-- A divided road can have one navigation path per carriageway. Intersect
-- the cross-section with neighbouring one-way segments. Only the longer
-- path sets the spacing, with the outer shoulder used on either side.
local function indexLane(lanes,e)
  local a,b=e.a,e.b
  for i=floor((min(a.x,b.x)-20)/40),floor((max(a.x,b.x)+20)/40) do
    for j=floor((min(a.y,b.y)-20)/40),floor((max(a.y,b.y)+20)/40) do
      local k=key(i,j)
      local bucket=lanes[k] or {}
      bucket[#bucket+1]=e
      lanes[k]=bucket
    end
  end
end
local function outer(lanes,row,x,y,z,nx,ny,r)
  local ox,oy,oz,width,reach=x,y,z,r,r
  for _,e in ipairs(lanes[key(floor(x/40),floor(y/40))] or {}) do
    if e.row~=row then
      local a,b=e.a,e.b
      local dx,dy=b.x-a.x,b.y-a.y
      local cross=dx*ny-dy*nx
      if math.abs(cross)>.96*e.len then
        local t=((x-a.x)*ny-(y-a.y)*nx)/cross
        if t>=0 and t<=1 then
          local px,py,h=a.x+t*dx,a.y+t*dy,a.z+t*(b.z-a.z)
          local w=e.ra+t*(e.rb-e.ra)
          local d=(px-x)*nx+(py-y)*ny
          if math.abs(d)<r+w+5 and math.abs(h-z)<2 then
            if priority(e.row,row) then return end
            if d+w>reach then ox,oy,oz,width,reach=px,py,h,w,d+w end
          end
        end
      end
    end
  end
  return ox,oy,oz,width
end

-- Independent roads can converge at a fork or a ramp. Reserve space first
-- for the main road, even when the map stores the branch first.
local function reserve(grid,x,y,z,nx,ny,r)
  local i,j=floor(x/32),floor(y/32)
  local px,py=x+nx*r,y+ny*r
  for u=i-1,i+1 do
    for v=j-1,j+1 do
      local points=grid[key(u,v)]
      if points then
        for _,p in ipairs(points) do
          if math.abs(p.z-z)<3 and ((p.x-x)^2+(p.y-y)^2<12^2 or
              (p.px-px)^2+(p.py-py)^2<10^2) then return false end
        end
      end
    end
  end
  local k=key(i,j)
  local points=grid[k] or {}
  points[#points+1]={x=x,y=y,z=z,px=px,py=py}
  grid[k]=points
  return true
end

function M.plan(nodes,sites,emit,work)
  local graph,edges={},{}
  for id,n in pairs(nodes) do
    for to,l in pairs(n.links or {}) do
      local m=nodes[to]
      if m and m.pos and n.pos and (not (m.links and m.links[id]) or tostring(id)<tostring(to)) then
        local drive=l.drivability or 1
        local a,b=graph[id] or vertex(n),graph[to] or vertex(m)
        local len=sqrt((b.x-a.x)^2+(b.y-a.y)^2)
        if drive>=minDrive and len>.1 and len<=1500 then
          graph[id],graph[to]=a,b
          a.degree,b.degree=a.degree+1,b.degree+1
          if l.type~='private' and min(a.r,b.r)>=1.5 then
            local ra,rb=l.inRadius,l.outRadius
            if l.inNode==to then ra,rb=rb,ra end
            local e={a=a,b=b,len=len,ra=ra or a.r,rb=rb or b.r,oneWay=l.oneWay}
            edges[#edges+1]=e
            a[#a+1],b[#b+1]=e,e
          end
        end
      end
    end
    work()
  end
  local junction=junctions(graph)
  local point=vec3()
  local function rural(x,y,z,r)
    if not clear(junction,x,y,z,r) then return false end
    if sites and sites.getZonesForPosition then
      point:set(x,y,z)
      for _,zone in ipairs(sites:getZonesForPosition(point)) do
        if builtUp(zone) then return false end
      end
    end
    return true
  end
  local rows,lanes,reserved={},{},{}
  local function walk(v,e)
    local chain,length={},0
    local start=v
    while e and not e.used do
      e.used=true
      chain[#chain+1]=e
      length=length+e.len
      v=other(e,v)
      e=onward(v,e)
      work()
    end
    if length<spacing then return end
    local reverse=earlier(v,start)
    local row={start=reverse and v or start,last=reverse and start or v,
               reverse=reverse,loop=start==v,chain=chain,length=length}
    rows[#rows+1]=row
    for _,edge in ipairs(chain) do
      if edge.oneWay then edge.row=row indexLane(lanes,edge) end
    end
  end
  local function place(row)
    local chain,length,loop=row.chain,row.length,row.loop
    local count=loop and max(2,2*floor(length/(2*spacing)+.5)) or floor(length/spacing)
    local stride=loop and length/count or spacing
    local at=(length-(count-1)*stride)/2
    -- Canonical orientation even if the table iteration order changes.
    local reverse,v=row.reverse,row.start
    local side=1
    for i=1,#chain do
      local f=chain[reverse and (#chain+1-i) or i]
      local w=other(f,v)
      local dx,dy,dz=w.x-v.x,w.y-v.y,w.z-v.z
      local r1,r2=f.ra,f.rb
      if v==f.b then r1,r2=r2,r1 end
      while at<f.len do
        local t=at/f.len
        local x,y,z=v.x+t*dx,v.y+t*dy,v.z+t*dz
        local r=r1+t*(r2-r1)
        local nx,ny=-side*dy/f.len,side*dx/f.len
        if f.oneWay then x,y,z,r=outer(lanes,row,x,y,z,nx,ny,r) end
        if x and rural(x,y,z,r) and reserve(reserved,x,y,z,nx,ny,r) then
          emit(x,y,z,nx,ny,r)
          side=-side
        end
        at=at+stride
        work()
      end
      at=at-f.len
      v=w
    end
  end
  -- Start at ends, never halfway down a chain of short segments.
  for _,e in ipairs(edges) do
    if not e.used then
      if not onward(e.a,e) then walk(e.a,e)
      elseif not onward(e.b,e) then walk(e.b,e) end
    end
    work()
  end
  -- A closed circuit has no end. Choose a stable first edge and use an
  -- even number of markers so the seam also alternates.
  local loops={}
  for _,e in ipairs(edges) do
    if not e.used then
      if earlier(e.b,e.a) then e.a,e.b,e.ra,e.rb=e.b,e.a,e.rb,e.ra end
      loops[#loops+1]=e
    end
  end
  table.sort(loops,function(a,b)
    if a.a==b.a then return earlier(a.b,b.b) end
    return earlier(a.a,b.a)
  end)
  for _,e in ipairs(loops) do if not e.used then walk(e.a,e) end end
  table.sort(rows,priority)
  for _,row in ipairs(rows) do place(row) end
end
return M
