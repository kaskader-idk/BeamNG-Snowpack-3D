-- Conservative surface flow on the active part of the snow field.
-- Each block owns the east and north faces of 5x5 columns. An unloaded
-- neighbour is a closed boundary. Never guess a floor below a bridge.
local field=require('snowpack/field')
local M={}
local floor,min,max,abs=math.floor,math.min,math.max,math.abs
-- Half as many blocks per step as the former 30 Hz solver. Even with
-- a full queue this caps work at 1,080 blocks per simulated second.
local block,limit,period,budget=5,768,1/60,18
local depthAt,queued,qx,qy,qt,head,count,time,shifted,tick
local hull,held,holdAge
local function enqueue(x,y)
  local k=field.key(x,y)
  if queued[k] or count==limit then return end
  local index=(head+count)%limit
  queued[k],qx[index],qy[index],qt[index]=true,x,y,tick
  count=count+1
end
local function wake(x,y)
  local i,j=floor(x/block),floor(y/block)
  enqueue(i,j)
  if x==i*block then enqueue(i-1,j) end
  if y==j*block then enqueue(i,j-1) end
end
function M.reset(sample)
  depthAt,queued,qx,qy,qt=sample,{},{},{},{}
  head,count,time,shifted,tick=0,0,0,0,0
  hull,held,holdAge=nil,{},0
  field.onChange(sample and wake)
end
function M.stats() return count or 0,shifted or 0 end

-- A block projected onto both sill axes is entirely covered, entirely
-- outside, or requires checking individual cells. A fully covered block
-- stays asleep until a corner emerges, even if the car moves every tick.
local function coverage(x,y)
  if not hull then return end
  local u,v=x*hull.fx+y*hull.fy-hull.x,y*hull.fx-x*hull.fy-hull.y
  local a,b=abs(u+hull.du),abs(v+hull.dv)
  if a+hull.extent<=hull.rx and b+hull.extent<=hull.ry then return true end
  if a<=hull.rx+hull.extent and b<=hull.ry+hull.extent then return false,u,v end
end

-- A sill holds back the bank until it passes. Sleep on blocked faces
-- instead of continuously pushing powder through a parked vehicle.
-- Use projected world coordinates in cells, including while reversing.
function M.hold(packet,heights)
  if not depthAt then return end
  local nextHull
  if packet and heights and next(heights) and type(packet.fx)=='number' and type(packet.fy)=='number' then
    local fx,fy=packet.fx,packet.fy
    local len=math.sqrt(fx*fx+fy*fy)
    if len>.1 then
      fx,fy=fx/len,fy/len
      local l,r,a,b=math.huge,-math.huge,math.huge,-math.huge
      for i=1,#packet,4 do
        local id=packet[i]
        if heights[id] and id>=0 and type(packet[i+1])=='number' and type(packet[i+2])=='number' then
          local x,y=packet[i+1]/field.step,packet[i+2]/field.step
          local u,v=x*fx+y*fy,y*fx-x*fy
          l,r,a,b=min(l,u),max(r,u),min(a,v),max(b,v)
        end
      end
      if l<=r and r-l<250 and b-a<60 then
        local half=block*.5
        nextHull={fx=fx,fy=fy,x=(l+r)*.5,y=(a+b)*.5,rx=(r-l)*.5+.55,ry=(b-a)*.5+.35,
          du=half*(fx+fy),dv=half*(fx-fy),extent=half*(abs(fx)+abs(fy))}
      end
    end
  end
  holdAge=0
  if hull and nextHull and abs(nextHull.fx-hull.fx)<.00001 and abs(nextHull.fy-hull.fy)<.00001
      and abs(nextHull.x-hull.x)+abs(nextHull.y-hull.y)+abs(nextHull.rx-hull.rx)+abs(nextHull.ry-hull.ry)<.2 then return end
  hull=nextHull
  for k,x in pairs(held) do
    local y=k-field.key(x,0)
    if not coverage(x*block,y*block) then
      if queued[k]==held then queued[k]=nil end
      enqueue(x,y)
      held[k]=nil
    end
  end
end

-- A shedding packet already has a ballistic landing point. Spread its
-- volume over the four surrounding samples on the same exposed deck.
local weights={}
function M.land(x,y,z,volume,dirty)
  if not depthAt or not volume or volume<=0 then return 0 end
  local step=field.step
  x,y=x/step,y/step
  local i,j=floor(x),floor(y)
  local sum=0
  for k=0,3 do
    local a,b=i+k%2,j+floor(k/2)
    local h,d=depthAt(a,b)
    local w=0
    if h and d>.006 and h<=z+.08 and z-h<4 then
      w=(1-abs(a-x))*(1-abs(b-y))
    end
    weights[k],sum=w,sum+w
  end
  if sum==0 then return 0 end
  local placed=0
  for k=0,3 do
    if weights[k]>0 then
      local a,b=i+k%2,j+floor(k/2)
      local h,d=depthAt(a,b)
      local v=field.column(a,b,h)
      local add=min(volume*weights[k]/sum/(step*step),max(0,.42-v*d))
      if add>0 then
        field.setColumn(a,b,h,v+add/d,dirty)
        wake(a,b)
        placed=placed+add*step*step
      end
    end
  end
  return placed
end

-- Work in metres, not fractions. Otherwise a 30 cm bank spilling into a
-- shallow rut or a partly ploughed road would lose mass at the interface.
local base,depth,value,top,free,hard,change,inside={},{},{},{},{},{},{},{}
local blocked,rate,cap,cutoff
local function flux(a,b)
  if not top[a] or not top[b] or (value[a]==0 and value[b]==0) then return end
  if top[a]<top[b] then a,b=b,a end
  if free[a]<=0 then return end
  -- Fresh, undercut powder collapses at a shallower angle than packed
  -- snow. Do not erode an untouched hillside just because of its grade.
  local rest=field.step*(.56+hard[a])
  local excess=top[a]-top[b]-max(rest,base[a]-base[b])
  if excess<.003 then return end
  if inside[b] then blocked=true return end
  -- Four faces share the mobile layer. Bound the total outflow and
  -- prevent a small column on a steep step from draining in one tick.
  local h=min(rate*excess,rate*free[a],cap)
  if h<cutoff then return end
  change[a],change[b]=change[a]-h,change[b]+h
  shifted=shifted+h*field.step^2
end
local function relax(x,y,dirty,elapsed)
  local size=block+1
  blocked=false
  local covered,u,v=coverage(x,y)
  if covered then
    local k=field.key(x/block,y/block)
    -- Distinguish an occupied block from a partially blocked one that
    -- can still receive and shed material on the exposed side.
    held[k],queued[k]=x/block,held
    return
  end
  -- Split the transport budget between consecutive 60 Hz passes.
  -- A block which waited an extra tick may spend the full 1/30 s
  -- allowance, but never more (four faces can share the same source).
  local scale=elapsed==1 and .5 or 1
  rate,cap,cutoff=.245*scale,.073*scale,.0004*scale
  for j=0,block do
    -- The northeast corner is not incident to an owned face.
    for i=0,(j==block and block-1 or block) do
      local k=j*size+i
      local z,d=depthAt(x+i,y+j)
      change[k],top[k]=0,nil
      if z and d and d>.006 then
        local v,packed,bed=field.column(x+i,y+j,z)
        base[k],depth[k],value[k],top[k]=z,d,v,z+d*(1+v)
        -- Compression and burial increase cohesion. Only the upper
        -- layer or newly piled material can spill back into a track.
        -- A loose bank can roll over an older, denser base. Do not
        -- make the whole face rigid when the first tyre compacted it.
        hard[k]=min(.55,packed*.36+max(0,-v)*.38)
        free[k]=max(0,d*(v-min(bed or 0,-max(.10,.68-.30*packed))))
      end
      inside[k]=u and abs(u+i*hull.fx+j*hull.fy)<=hull.rx and abs(v+j*hull.fx-i*hull.fy)<=hull.ry
    end
  end
  for j=0,block-1 do
    for i=0,block-1 do
      local k=j*size+i
      flux(k,k+1)
      flux(k,k+size)
    end
  end
  if blocked then held[field.key(x/block,y/block)]=x/block end
  for j=0,block do
    for i=0,(j==block and block-1 or block) do
      local k=j*size+i
      if change[k]~=0 then
        field.setColumn(x+i,y+j,base[k],value[k]+change[k]/depth[k],dirty)
        wake(x+i,y+j)
      end
    end
  end
end
function M.update(dt,dirty)
  if not depthAt or dt<=0 then return end
  if hull then
    holdAge=holdAge+dt
    if holdAge>.36 then M.hold() end
  end
  if count==0 then time=0 return end
  time=min(8*period,time+dt)
  while time>=period do
    time=time-period
    tick=tick+1
    for _=1,min(count,budget) do
      local x,y,elapsed=qx[head],qy[head],tick-qt[head]
      head,count=(head+1)%limit,count-1
      queued[field.key(x,y)]=nil
      relax(x*block,y*block,dirty,elapsed)
    end
  end
end
return M
