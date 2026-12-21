-- Kopf eines Testlaufs ohne BeamNG-Installation (vec3, quat, Engine-Attrappen).
package.path="src/lua/ge/extensions/?.lua;"..package.path
local abs,min=math.abs,math.min
local function makeVec(x,y,z)
  -- Engine-attrappe: vec3(v) mit einem Vektor-Objekt liefert dessen Kopie.
  if type(x)=='table' then return makeVec(x.x,x.y,x.z) end
  local v={x=x or 0,y=y or 0,z=z or 0}
  function v:length() return math.sqrt(self.x^2+self.y^2+self.z^2) end
  function v:set(a,b,c) self.x,self.y,self.z=a,b,c end
  function v:dot(o) return self.x*o.x+self.y*o.y+self.z*o.z end
  function v:cross(o) return makeVec(self.y*o.z-self.z*o.y,self.z*o.x-self.x*o.z,self.x*o.y-self.y*o.x) end
  function v:normalized() local l=self:length() if l>0 then self.x,self.y,self.z=self.x/l,self.y/l,self.z/l end return self end
  return v
end
function quatFromDir(d,up)
  return {x=0,y=0,z=0,w=1,
    mul=function(self,o) return makeVec(o.x,o.y,o.z) end}
end
quat={mul=function(a,b) return b end}
local objects,world,frame={}, {}, 0
local measure,slices=false,{}
local field=require('snowpack/field')
local size,spacing=field.size,field.step*2
local function key(x,y)
  return field.key(math.floor(x/spacing+.5),math.floor(y/spacing+.5))
end
function createObject(kind)
  local o={children={},fields={}}
  function o:registerObject(name)
    if name~='' then objects[name]=self self.name=name end
  end
  function o:setField(k,l,v) self.fields[k..l]=v end
  function o:getField(k,l) return self.fields[k..l] end
  function o:setHidden(v) self.hidden=v end
  function o:addObject(c) self.children[c]=true c.parent=self end
  function o:delete()
    if self.name then objects[self.name]=nil end
    if self.parent then self.parent.children[self]=nil end
    world[self]=nil
    slices[self]=nil
    for c in pairs(self.children) do c:delete() end
  end
  function o:createMesh(data)
    -- Copy coordinates before the renderer reuses its scratch arrays.
    -- Ignore distant blocks, whose sides span eight local tiles.
    local v=data[1][1].verts
    if measure then
      -- Slice the actual triangles along the right tyre. A lower rut
      -- is invisible if any earlier generation or far block covers it.
      local faces=data[1][1].faces
      local row={}
      slices[self]=row
      self.built=frame
      if v[1].y<=.8 and v[#v].y>=.8 then
        for i=1,#faces,3 do
          local a,b,c=v[faces[i].v+1],v[faces[i+1].v+1],v[faces[i+2].v+1]
          if min(a.y,b.y,c.y)<=.8 and math.max(a.y,b.y,c.y)>=.8 then
            local x0,x1=min(a.x,b.x,c.x),math.max(a.x,b.x,c.x)
            local ux,uy,vx,vy=b.x-a.x,b.y-a.y,c.x-a.x,c.y-a.y
            local area=ux*vy-uy*vx
            for j=math.ceil(x0/spacing-1e-5),math.floor(x1/spacing+1e-5) do
              local x,y=j*spacing-a.x,.8-a.y
              local u,t=(x*vy-y*vx)/area,(y*ux-x*uy)/area
              if u>=-1e-5 and t>=-1e-5 and t+u<=1.00001 then
                row[j]=a.z+u*(b.z-a.z)+t*(c.z-a.z)
              end
            end
          end
        end
      end
    end
    if abs(v[#v].x-v[1].x-size)>.001 then return end
    self.left,self.right,self.bottom,self.top=v[1].x,v[#v].x,v[1].y,v[#v].y
    self.built,self.marks=frame,{}
    for _,q in ipairs(v) do
      if q.z>0 and q.z<.09 then self.marks[key(q.x,q.y)]=true end
    end
    world[self]=true
  end
  return o
end
scenetree={findObject=function(n) return objects[n] end,findClassObjects=function(k)
  if k=='Material' then return {'tree','road'} else return {} end end,MissionGroup=createObject('group')}
-- Ebene Fläche auf z=0, sonst dasselbe Verhalten wie im Spiel.
function castRayStatic(pt,d,len)
  if d.z<0 and pt.z>=0 then return min(pt.z/ -d.z,len) end
  return len
end
local p,velocity=makeVec(0,0,.5),makeVec()
local v={getID=function() return 7 end,getPosition=function()return p end,
  queueLuaCommand=function()end,getVelocity=function()return velocity end}
be={getPlayerVehicle=function()return v end,getObjectByID=function()return v end}
FS={fileExists=function()return true end}
snowWeather_core={}
snowWeather_nature={getRoadStage=function()return 5 end}
package.loaded['snowWeather/settings']={values={snowLevel=1,trackSeconds=600,enabled=true,modEnabled=true}}
package.loaded['snowWeather/ground']={appliedStage=function()return 5 end}
package.loaded['snowWeather/util']={safeCall=pcall}
function setExtensionUnloadMode()end
function log(level,tag,msg) if level=='E' then error(msg) end end
function getCameraPosition() return nil end
function vec3(x,y,z) return makeVec(x,y,z) end
local layer=require("snowpackLayer")
local function tick(dt)
  frame=frame+1
  layer.onPreRender(dt,dt)
  local s=layer.status()
  assert(s.active and not s.failed,'layer stopped')
  return s
end

-- Check actual wheel marks both at submission and after the simulated
-- two-frame upload. Neither untouched tiles nor background work can pass.
local function marked(x,y,age)
  local k=key(x,y)
  for o in pairs(world) do
    if not o.hidden and frame-o.built==age and o.marks[k] then return true end
  end
  return false
end

local function ahead(dir)
  -- Follow only contiguous, uploaded tiles from the car to the front.
  local tiles={}
  for o in pairs(world) do
    if not o.hidden and frame-o.built>=2 and o.bottom<.8 and o.top>.8 then
      tiles[math.floor(o.left/size+.5)]=dir>0 and o.right or o.left
    end
  end
  local i=math.floor(p.x/size)
  assert(tiles[i],'no snow under car')
  while tiles[i+dir] do i=i+dir end
  return dir*(tiles[i]-p.x)
end

local function drive(fps,dir,both)
  local dt=1/fps
  p.x,velocity.x=0,0
  layer.onExtensionLoaded()
  for i=1,16 do tick(dt) end
  velocity.x=dir*120/3.6
  local minimum,contacts=math.huge,{}
  local frames=2*fps
  for i=1,frames+2 do
    if i<=frames then
      p.x=i*velocity.x*dt
      local wheel=p.x-dir*1.6
      local packet={1,wheel,-.8,0,.235,3900,0,2,wheel,.8,0,.235,3900,0}
      if both then
        wheel=p.x+dir*1.6
        for _,value in ipairs({3,wheel,-.8,0,.235,3900,0,4,wheel,.8,0,.235,3900,0}) do
          packet[#packet+1]=value
        end
      end
      layer.receive(7,packet)
      contacts[i]=wheel
    else
      velocity.x=0
    end
    local s=tick(dt)
    assert(s.coreReady==9,'missing core tile at frame '..frame)
    assert(s.presses==min(i,frames)*(both and 4 or 2),'wheel contact lost at frame '..frame)
    for _,y in ipairs({-.8,.8}) do
      if contacts[i] then assert(marked(contacts[i],y,0),'no new wheel cut at frame '..frame) end
      if i>2 then assert(marked(contacts[i-2],y,2),'missing uploaded cut at frame '..frame) end
    end
    if i*dt>.5 then minimum=min(minimum,ahead(dir)) end
  end
  -- With no lead the front edge falls back to ~5 m at 15 FPS.
  assert(minimum>(fps==15 and 10 or 13),'insufficient front coverage '..minimum)
  for i=1,fps do tick(dt) end
  assert(ahead(dir)<4.2*size,'window did not return to car after braking')
  layer.onExtensionUnloaded()
  assert(not next(world),'mesh survived unload')
  return minimum
end

local forward=drive(15,1)
drive(60,1,true)
local reverse=drive(60,-1)
local function top(x,age)
  local j=math.floor(x/spacing+.5)
  local z=-1
  for o,row in pairs(slices) do
    if not o.hidden and frame-o.built>=age and row[j] then z=math.max(z,row[j]) end
  end
  assert(z>0,'uncovered tyre line at '..x)
  return z
end
local function latency(fps,dir)
  measure=true
  local dt=1/fps
  p.x,velocity.x=0,0
  layer.onExtensionLoaded()
  for i=1,24 do tick(dt) end
  velocity.x=dir*120/3.6
  local sum,peak,n=0,0,0
  local front
  for i=1,2*fps do
    -- Vehicle Lua pose, before-physics GE pose, then rendered pose.
    local old=p.x-velocity.x*dt
    local a,b=old+dir*1.6,old-dir*1.6
    layer.receive(7,{1,a,-.8,0,.235,3900,0,2,a,.8,0,.235,3900,0,
      3,b,-.8,0,.235,3900,0,4,b,.8,0,.235,3900,0},{old,0,.5})
    p.x=p.x+velocity.x*dt
    front=p.x+dir*1.6
    tick(dt)
    if i>=6 then
      assert(field.displacement(front,.8,0)<-.35,'physics pose behind vehicle')
      assert(field.displacement(front+dir*.6,.8,0)==0,'forecast reached physics')
      local gap=0
      while gap<6 and top(front-dir*gap,1)>.09 do gap=gap+spacing end
      sum,peak,n=sum+gap,math.max(peak,gap),n+1
    end
  end
  velocity.x=0
  for i=1,15 do tick(dt) end
  assert(top(front+dir*.7,2)>.1,'stale preview after stop')
  assert(sum/n<.15 and peak<.85,'visible lag '..sum/n..' peak '..peak)
  -- A queued pose must not survive a reset or vehicle switch.
  local before=layer.status().reports
  layer.receive(7,{1,p.x-dir,.8,0,.235,3900,0},{p.x-dir,0,.5})
  layer.onVehicleResetted(7)
  p.x=p.x+dir*50
  tick(dt)
  assert(layer.status().reports==before,'queued report survived reset')
  assert(field.displacement(p.x,.8,0)==0,'stamp crossed reset')
  layer.onExtensionUnloaded()
  assert(not next(slices))
  return string.format('%d FPS average %.2f m peak %.2f m',fps,sum/n,peak)
end
local forward60,reverse24,forward24=latency(60,1),latency(24,-1),latency(24,1)
-- The transient surface may survive a display frame between reports,
-- but never propagate to another level, a U-turn or a lost contact.
local preview=require('snowpack/preview')
local t={mesh=true,x=0,y=0}
local tiles={[field.key(0,0)]=t}
local wheels={{time=1,x=1,y=1,z=0,dx=.5,dy=0,width=.25,rut=.8}}
preview.prepare(tiles,wheels,1,.5,0,1/60,1,1)
assert(preview.sample(t.grooves,1.8,1,0,0)<-.4)
assert(preview.sample(t.grooves,1.8,1,3,0)==0)
local grooves=t.grooves
preview.prepare(tiles,wheels,1+1/120,.25,0,1/120,2,1)
assert(t.grooves==grooves)
preview.prepare(tiles,wheels,1,-.5,0,1/60,3,1)
assert(not t.grooves)
preview.prepare(tiles,{},1,.5,0,1/60,4,1)
assert(not t.grooves)
t.contour=true
preview.prepare(tiles,wheels,1,.5,0,1/60,5,1)
assert(not t.grooves)
return string.format('PASS 120 km/h, min visible ahead %.1f m at 15 FPS, %.1f m reversed at 60 FPS, same-frame wheel uploads. Forward %s, reverse %s, forward %s',forward,reverse,forward60,reverse24,forward24)
