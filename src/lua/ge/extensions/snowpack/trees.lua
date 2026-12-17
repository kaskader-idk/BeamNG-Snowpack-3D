-- Snow on foliage uses the parent's existing cutouts. A shared material is
-- the smallest unit of coverage. Loose powder can fall locally from a nearby
-- crown, without changing any forest instances or the collision geometry.
local M={}
local min,max,abs,sin,cos=math.min,math.max,math.abs,math.sin,math.cos
local function unit(x) return max(0,min(1,x)) end
local function close(a,b) return a and b and abs(a-b)<.0001 end
local saved,list,index,delay={},nil,1,0
local cover,step,loose,events,bursts=nil,nil,0,0,0
local object,flight,disabled
local NAME='Snowpack3DTransientTreePowder'

local function adjust(name,nature,restore)
  local old=saved[name]
  local kind=nature.getKind(name)
  if kind~='leaf' and kind~='bark' then return end
  local layer=nature.snowBase(name)
  if not layer then return end
  local mat=scenetree.findObject(name)
  if not mat or not mat.reload then return end
  local map=mat:getField('opacityDetailMap',layer)
  if not map or not map:lower():find('/snowweather/nature/',1,true) then return end
  local id=mat:getId()
  local value=tonumber(mat:getField('opacityFactor',layer))
  local detail=tonumber(mat:getField('detailOpacityMapStrength',layer))
  if not value or not detail then return end
  local ours=old and old.id==id and old.layer==layer and old.map==map
    and close(old.v,value) and close(old.d,detail)
  local v,d
  if restore then
    if not ours then return end
    v,d=old.value,old.detail
  else
    if not ours then old={id=id,layer=layer,map=map,value=value,detail=detail} end
    -- Retain gaps on heavily loaded foliage and more exposed vertical bark.
    if kind=='leaf' then v,d=.44+.53*step,.94-.76*step
    else v,d=.21+.44*step,.98-.49*step end
    saved[name]=old
    old.v,old.d=v,d
  end
  if close(v,value) and close(d,detail) then return end
  mat:setField('opacityFactor',layer,tostring(v))
  mat:setField('detailOpacityMapStrength',layer,tostring(d))
  if mat.flush then mat:flush() end
  mat:reload()
  return true
end

local function materials(nature,dt)
  delay=delay-dt
  if not list and delay<=0 then
    list,index=scenetree.findClassObjects('Material') or {},1
    delay=14
  end
  if not list then return end
  -- Bound work even on maps with thousands of streamed materials.
  for _=1,48 do
    local name=list[index]
    if not name then list=nil break end
    index=index+1
    local ok,changed=pcall(adjust,name,nature,false)
    if ok and changed then break end
  end
end

-- A single reusable spray of soft-edged, irregular fragments. Animated by
-- transform only, so no geometry is uploaded while the powder is falling.
local function makeSpray()
  local p={verts={},normals={},faces={},uvs={},
    material=scenetree.findObject('snowwx_groundSnow') and 'snowwx_groundSnow' or 'Snowpack3DOutdoorPowder'}
  local function vertex(x,y,z,nx,ny,nz)
    local k=#p.verts+1
    p.verts[k]={x=x,y=y,z=z}
    p.normals[k]={x=nx,y=ny,z=nz}
    p.uvs[k]={u=x+.43*y,v=z-.56*y}
  end
  local function face(a,b,c)
    for _,k in ipairs({a,b,c}) do p.faces[#p.faces+1]={v=k,n=k,u=k} end
  end
  for i=1,27 do
    local base=#p.verts
    local t=i*2.4
    local r=.009+.042*(1-i/28)^3
    local x,y,z=.014*i*cos(t),.010*i*sin(t),.013*i*sin(4*t)
    vertex(x,y,z+.7*r,0,0,1)
    vertex(x,y,z-.8*r,0,0,-1)
    for k=0,5 do
      local a=t+k*math.pi/3
      vertex(x+r*cos(a),y+.86*r*sin(a),z,cos(a),sin(a),0)
      local b,c=base+2+k,base+2+(k+1)%6
      face(base,c,b)
      face(base+1,b,c)
    end
  end
  object=createObject('ProceduralMesh')
  object:registerObject(NAME)
  object.canSave=false
  object.decalSurface='0'
  scenetree.MissionGroup:addObject(object.obj or object)
  object:setHidden(true)
  object:setField('collisionType',0,'None')
  object:createMesh({{p}})
end

local evergreen={'pine','spruce','fir','douglasfir','conifer','cedar','hemlock','redwood','evergreen'}
local other={'tree','oak','birch','willow','beech','maple','poplar'}
local skip={'blocker','wall','dead','chopped','group','fallen','stump','log'}
local function match(path,names)
  for _,word in ipairs(names) do if path:find('%f[%a]'..word) then return true end end
end
local function release(settings,depth,wind)
  local position=core_camera and core_camera.getPosition or getCameraPosition
  local rotation=core_camera and core_camera.getQuat or getCameraQuat
  if not (core_forest and core_forest.getForestObject and position and createObject) then return end
  local forest=core_forest.getForestObject()
  if not forest then return end
  local cam=position()
  local dir=rotation and rotation()*vec3(0,1,0)
  local items=forest:getData():getItemsCircle(cam,28)
  if not items or #items==0 then return end
  local best,chosen
  -- No permanent cache of ForestItem handles. They can expire on streaming.
  for j=1,min(#items,48) do
    local item=items[1+(j-1+events*11)%#items]
    local data=item:getData()
    local shape=data and tostring(data:getShapeFile()):lower():match('[^/]+$') or ''
    if not match(shape,skip) and (match(shape,evergreen) or (not settings.bareTrees and match(shape,other))) then
      local box=item:getWorldBox()
      local lo,hi=box.minExtents,box.maxExtents
      local height=hi.z-lo.z
      local x,y=(hi.x+lo.x)*.5,(hi.y+lo.y)*.5
      local dx,dy=x-cam.x,y-cam.y
      local dist=math.sqrt(dx*dx+dy*dy)
      local dot=dir and (dx*dir.x+dy*dir.y)/max(1,dist) or 1
      if height>=3 and dist>3 and dot>.45 then
        local score=dist*(1.3-dot)*(1+.23*sin(events+j))
        if not best or score<best then
          best=score
          local reach=min(2.4,.29*min(hi.x-lo.x,hi.y-lo.y))/dist
          chosen={x=x-dx*reach,y=y-dy*reach,z=lo.z+height*(.54+.12*sin(events*3.8)),base=lo.z}
        end
      end
    end
  end
  if not chosen then return end
  local f=chosen
  local distance=f.z-f.base
  if castRayStatic then
    local hit=castRayStatic(vec3(f.x,f.y,f.z),vec3(0,0,-1),distance)
    if hit and hit>=0 then distance=min(distance,hit) end
  end
  f.height=distance-depth
  if f.height<1 then return end
  local a=math.rad(tonumber(settings.windDirection) or 0)
  f.vx,f.vy,f.t=cos(a)*wind*.8,sin(a)*wind*.8,0
  if not object then makeSpray() end
  flight,bursts=f,bursts+1
end

function M.hide()
  flight=nil
  if object then object:setHidden(true) end
end

local function fall(dt)
  local f=flight
  f.t=f.t+dt
  local t=f.t
  -- Gravity with increasing drag, then a short fade into the snow.
  local z=4.2*(t-(1-math.exp(-2.33*t))/2.33)
  if z>=f.height or t>4 then M.hide() return end
  local s=(.55+.6*min(t,1.3))*unit((f.height-z)*1.8)*unit((4-t)*2)
  object:setScale(vec3(s,s,s))
  object:setPosRot(f.x+t*f.vx,f.y+t*f.vy,f.z-z,0,0,sin(.8*t),cos(.8*t))
  object:setHidden(false)
end

local function update(depth,dt,sim)
  local nature=snowWeather_nature
  if not (nature and nature.snowBase and nature.getKind) then return end
  local s=require('snowWeather/settings').values
  local intensity=s.snowfall and unit(tonumber(s.intensity) or .5) or 0
  local wind=unit((tonumber(s.wind) or 0)*.5)
  local k=core_environment and core_environment.getTemperatureK and core_environment.getTemperatureK()
  local thaw=(k and k>0) and unit((k-273.15)/10) or 0
  local base=.81*(1-math.exp(-5*depth))
  local target=unit(base+.27*intensity)*(1-.32*thaw-.09*wind)
  cover=cover or target
  if sim>0 then
    -- Slow changes in attached cover. Loose snow that exceeds the remaining
    -- capacity slips off, sooner with wind or thaw. A dry canopy cannot
    -- regenerate powder indefinitely.
    cover=target+(cover-target)*math.exp(-sim*(.10+.11*thaw))
    local limit=1-.31*wind-.20*thaw
    loose=loose+sim*intensity*(.015+.072*cover)*(1-.5*thaw)
    if loose>=limit then
      loose=loose%limit
      events=events+1
      if next(saved) and not flight then release(s,depth,wind) end
    end
    if flight then fall(sim) end
  end
  -- Hysteresis prevents tiny temperature changes from reloading all foliage.
  if not step or abs(cover-step)>.076 then
    step=math.floor(cover*10+.5)*.1
    delay=0
  end
  materials(nature,dt)
end

function M.reset()
  for name in pairs(saved) do pcall(adjust,name,snowWeather_nature,true) end
  saved,list,index,delay={},nil,1,0
  cover,step,loose,events,bursts=nil,nil,0,0,0
  object,flight,disabled=nil,nil,false
  local old=scenetree and scenetree.findObject and scenetree.findObject(NAME)
  if old then old:delete() end
end
function M.update(depth,dt,sim)
  if disabled then return end
  local ok,err=pcall(update,depth,dt or 0,max(0,sim or 0))
  if not ok then
    pcall(M.reset)
    disabled=true
    if log then log('W','snowpackTrees',tostring(err)) end
  end
end
function M.status()
  local count=0
  for _ in pairs(saved) do count=count+1 end
  return {materials=count,cover=cover or 0,loose=loose,shed=events,bursts=bursts,
    falling=flight~=nil,disabled=disabled or false}
end
return M
