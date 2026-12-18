-- Conservative surface flow on the active part of the snow field.
-- Each block owns the east and north faces of 5x5 columns. An unloaded
-- neighbour is a closed boundary. Never guess a floor below a bridge.
local field=require('snowpack/field')
local M={}
local floor,min,max,abs=math.floor,math.min,math.max,math.abs
local block,limit,period=5,768,1/30
local depthAt,queued,qx,qy,head,count,time,shifted
local function enqueue(x,y)
  local k=field.key(x,y)
  if queued[k] or count==limit then return end
  local index=(head+count)%limit
  queued[k],qx[index],qy[index]=true,x,y
  count=count+1
end
local function wake(x,y)
  local i,j=floor(x/block),floor(y/block)
  enqueue(i,j)
  if x==i*block then enqueue(i-1,j) end
  if y==j*block then enqueue(i,j-1) end
end
function M.reset(sample)
  depthAt,queued,qx,qy=sample,{},{},{}
  head,count,time,shifted=0,0,0,0
  field.onChange(sample and wake)
end
function M.stats() return count,shifted end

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
local base,depth,value,top,free,hard,change={},{},{},{},{},{},{}
local function flux(a,b)
  if not top[a] or not top[b] or (value[a]==0 and value[b]==0) then return end
  if top[a]<top[b] then a,b=b,a end
  if free[a]<=0 then return end
  local excess=top[a]-top[b]-field.step*(.82+hard[a])
  if excess<.003 then return end
  -- Four faces share the mobile layer. Bound the total outflow and
  -- prevent a small column on a steep step from draining in one tick.
  local h=min(.19*excess,.245*free[a],.036)
  if h<.0004 then return end
  change[a],change[b]=change[a]-h,change[b]+h
  shifted=shifted+h*field.step^2
end
local function relax(x,y,dirty)
  local size=block+1
  for j=0,block do
    for i=0,block do
      local k=j*size+i
      local z,d=depthAt(x+i,y+j)
      change[k],top[k]=0,nil
      if z and d and d>.006 then
        local v,packed,bed=field.column(x+i,y+j,z)
        base[k],depth[k],value[k],top[k]=z,d,v,z+d*(1+v)
        -- Compression and burial increase cohesion. Only the upper
        -- layer or newly piled material can spill back into a track.
        hard[k]=min(1.65,packed*1.5+max(0,-v)*1.3)
        free[k]=max(0,d*(v-min(bed or 0,-max(.08,.38-.25*packed))))
      end
    end
  end
  for j=0,block-1 do
    for i=0,block-1 do
      local k=j*size+i
      flux(k,k+1)
      flux(k,k+size)
    end
  end
  for j=0,block do
    for i=0,block do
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
  if count==0 then time=0 return end
  time=min(4*period,time+dt)
  while time>=period do
    time=time-period
    for _=1,min(count,36) do
      local x,y=qx[head],qy[head]
      head,count=(head+1)%limit,count-1
      queued[field.key(x,y)]=nil
      relax(x*block,y*block,dirty)
    end
  end
end
return M
