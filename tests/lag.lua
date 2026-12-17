-- Kopf eines Testlaufs ohne BeamNG-Installation (vec3, quat, Engine-Attrappen).
package.path="src/lua/ge/extensions/?.lua;"..package.path
local abs,max,min=math.abs,math.max,math.min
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
local objects,world,builds={}, {}, 0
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
    for c in pairs(self.children) do c:delete() end
  end
  function o:createMesh(data)
    world[self]=true
    builds=builds+1
    self.due=2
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
local v={getID=function() return 7 end,getPosition=function()return makeVec(0,0,0.5) end,queueLuaCommand=function()end,getVelocity=function() local t=makeVec(0,0,0) function t:length() return 0 end return t end}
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
-- Nachlauf der feinen Schneedecke bei schneller Fahrt und niedriger Bildrate.
-- Misst, wie viele Meter hinter dem Auto die feinen Fliesen enden, und wie
-- viele Bilder eine frische Spur braucht, bis sie als Mesh vorliegt.
function vec3(x,y,z) return makeVec(x,y,z) end
local layer=require("snowpackLayer")
local field=require('snowpack/field')
local mesh=require('snowpack/mesh')
p=makeVec(0,0,0.5)
local v={getID=function() return 7 end,getPosition=function()return p end,queueLuaCommand=function()end,
  getVelocity=function() return makeVec(0,0,0) end}
be={getPlayerVehicle=function()return v end,getObjectByID=function()return v end}
frame=0
size=field.size
local function step()
  frame=frame+1
  layer.onPreRender(1/15,1/15)
  local s=layer.status()
  assert(s.active and not s.failed,'layer stopped')
  return s
end
layer.onExtensionLoaded()
for i=1,30 do step() end
-- Feines Fenster (7x7 Fliesen um die Mitte) endet bei (mitte+3,5)*size.
-- Dieselbe Rasterlogik wie mesh.move: Mitte plus Hysterese.
local centre
local function locate(x)
  local q=x/size
  if centre and math.abs(q-centre-0.5)<0.58 then return centre end
  return math.floor(q)
end
-- Raster wie in mesh.move: Mitte nur verschieben, wenn die Lage nicht
-- mehr im Hysteresebereich liegt.
local function rear(x)
  local nx=locate(x)
  if nx~=centre then centre=nx end
  -- Die feinen Fliesen reichen bis zur Mitte +2,5 Fliesen, gemessen vom
  -- Auto aus; der Vorhalt schiebt diese Kante nach vorn.
  return ((centre+0.5)+2.5)*size-x
end
local speed,frames=33.3,60
local worst,late=0,0
for i=1,frames do
  p.x=i*speed/15
  -- Zwei Radkontakte pro Bild, wie sie snowpackWheels liefert.
  local y=p.y
  layer.receive(7,{1,p.x-1.5,y-1.4,p.z-0.5,0.235,3900,0,2,p.x-1.5,y-1.4,p.z-0.5,0.235,3900,0})
  step()
  -- Abstand vom Auto bis zur hinteren Kante des feinen Fensters.
  local gap=rear(p.x)
  worst=worst==0 and gap or math.min(worst,gap)
  if gap<1.5 then late=late+1 end
end
print(string.format('120 km/h bei 15 FPS: mindestens %.1f m Schneedecke voraus, %d von %d Bildern unter 1,5 m',
  worst,late,frames))
assert(worst>1.5,'Schneedecke hängt hinter dem Auto: '..worst)
local s=layer.status()
assert((layer.status().builds or 0)>0,"kein Mesh gebaut")
assert(s.coreReady==9,'feine Fliesen fehlen: '..tostring(s.coreReady))
assert(s.active and not s.failed,'Schicht gestoppt')
print(string.format('gebaut: %d Meshes, %d feine Fliesen um das Auto, %d Stempel',
  s.builds,s.coreReady,s.presses))
-- Vorher (ohne Vorhalt) lagen es nur 0,6 m bis 6,9 m; mit Vorhalt bleibt
-- immer mindestens eine Fliese Luft zwischen Auto und Fensterrand.
-- Zweite Messung: wie schnell erscheint ein Abdruck am selben Fleck?
-- Die feine Fliese muss nach dem Stempel in diesem Bild schon neu gebaut
-- sein, nicht erst zwei bis drei Bilder später.
local function trackBuilds()
  return layer.status().builds
end
local before=trackBuilds()
layer.receive(7,{1,p.x-1.5,p.y-1.4,p.z-0.5,0.235,3900,0,2,p.x-1.5,p.y-1.4,p.z-0.5,0.235,3900,0})
step()
local after=trackBuilds()
print(string.format('Stempel und Neuaufbau im selben Bild: %s (%d Meshes)',after>before and 'ja' or 'nein',after-before))
assert(after>before,'Spur erscheint erst in einem späteren Bild')
layer.onExtensionUnloaded()
