-- Short-lived tread depressions for the two frames a replacement mesh
-- spends in flight. They never enter the displacement or resistance model.
local field=require('snowpack/field')
local M={}
local min,max,abs,sqrt,floor=math.min,math.max,math.abs,math.sqrt,math.floor
local size=field.size

local function extend(tiles,w,dx,dy,travel,frame)
  local moved=sqrt(w.dx*w.dx+w.dy*w.dy)
  local cosine=(w.dx*dx+w.dy*dy)/(moved*travel)
  if cosine<.78 then return end
  -- Follow the wheel's own last segment so yaw and sideslip also move
  -- the outer tyre. Shorten on sharp changes of direction or hard stops.
  local len=min(3,travel*2,moved*2)*min(1,(cosine-.78)*6)
  if len<.1 then return end
  local ux,uy=w.dx/moved,w.dy/moved
  local radius=min(.75,max(.08,w.width*.5))
  local reach=radius+.11
  local x,y=w.x+ux*len,w.y+uy*len
  local x0,x1=min(x,w.x)-reach,max(x,w.x)+reach
  local y0,y1=min(y,w.y)-reach,max(y,w.y)+reach
  local shape={x=w.x,y=w.y,z=w.z,ux=ux,uy=uy,len=len,
    radius=radius,sink=min(.96,w.rut),x0=x0,x1=x1,y0=y0,y1=y1}
  for j=floor(y0/size),floor(y1/size) do
    for i=floor(x0/size),floor(x1/size) do
      local t=tiles[field.key(i,j)]
      -- Leave broken ground, roofs and missing terrain to measured hits.
      if t and t.mesh and not (t.contour or t.eaves or t.retry) then
        local list=t.grooves or {}
        list[#list+1]=shape
        t.grooves,t.dirty,t.stamped=list,true,true
        if x>=t.x-reach and x<=t.x+size+reach and y>=t.y-reach and y<=t.y+size+reach then
          t.tip=frame
        end
      end
    end
  end
end

function M.prepare(tiles,wheels,time,dx,dy,dt,frame,lastReport)
  -- At 90+ FPS there may be a display frame between two contact
  -- packets. Do not rebuild the same tile just to erase the preview.
  if lastReport and time>lastReport and time-lastReport<1/60-1e-7
      and next(wheels) and dx*dx+dy*dy>.03^2 then return end
  for _,t in pairs(tiles) do
    t.grooves=nil
    if t.drawnGrooves then t.dirty,t.stamped=true,true end
  end
  if not wheels or not dt or dt<=0 or dt>.085 then return end
  local travel=sqrt(dx*dx+dy*dy)
  if travel<.095 or travel>min(4,dt*110+.1) then return end
  for _,w in pairs(wheels) do
    if w.time==time and w.rut and w.rut>.03 and w.dx then
      extend(tiles,w,dx,dy,travel,frame)
    end
  end
end

function M.sample(list,x,y,h,change)
  for i=1,#list do
    local q=list[i]
    if x>=q.x0 and x<=q.x1 and y>=q.y0 and y<=q.y1 then
      local dx,dy=x-q.x,y-q.y
      local along=dx*q.ux+dy*q.uy
      if along>=0 and abs(q.z-h)<.14+.24*along then
        local across=abs(dx*q.uy-dy*q.ux)
        if along>q.len then across=sqrt(across^2+(along-q.len)^2) end
        local weight=field.smooth((q.radius+.11-across)/.20)
        if weight>0 then
          local cut=max(0,change)*(1-weight)-q.sink*weight
          change=min(change,cut)
        end
      end
    end
  end
  return change
end
return M
