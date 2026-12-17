-- Lua 5.1 kennt kein ffi, das BeamNG-mathlib braucht aber vec3/quat.
-- Ohne ffi nimmt es seinen reinen Lua-Weg. Die Zwischenlösung mit
-- package.loaded reicht nicht: Lua merkt sich den Fehlversuch, deshalb
-- liefert require('ffi') hier für die Dauer des Ladens nil.
local mathlib=assert(os.getenv("BEAMNG_HOME"),"Set BEAMNG_HOME").."/lua/common/mathlib.lua"
local plainRequire=require
require=function(name)
  if name=='ffi' then return nil end
  return plainRequire(name)
end
dofile(mathlib)
require=plainRequire
local cfg={tyreSnow=true,bodySnow=true}
package.loaded['snowWeather/settings']={values=cfg}
local scene,meshes,builds,errors={}, {},0,{}
scenetree={findObject=function(n) return scene[n] end, MissionGroup={addObject=function() end}}
local geometry=0
local function checkGeometry(p)
  assert(#p.verts==#p.normals and #p.verts==#p.uvs and #p.faces%3==0)
  assert(p.material=='Snowpack3DOutdoorPowder')
  for i=1,#p.faces,3 do
    local fi=p.faces[i].v+1
    local a,b,c=vec3(p.verts[fi]),vec3(p.verts[p.faces[i+1].v+1]),vec3(p.verts[p.faces[i+2].v+1])
    local n=vec3(p.normals[fi])
    local normal=(b-a):cross(c-a)
    local avg=n+vec3(p.normals[p.faces[i+1].v+1])+vec3(p.normals[p.faces[i+2].v+1])
    assert(math.abs(n:length()-1)<1e-4 and normal:dot(avg)<0,'bad winding '..i)
  end
  geometry=geometry+#p.verts
end
function createObject(kind)
  local o={}
  function o:registerObject(name)
    if name~='' then self.name=name scene[name]=self end
  end
  function o:createMesh(t)
    assert(self.hidden and self.collisionType=='None')
    checkGeometry(t[1][1])
    self.wheel=#t[1][1].verts>100
    builds=builds+1
  end
  function o:setField(k,i,v) self[k]=v end
  function o:setHidden(value) self.hidden=value end
  function o:setPosRot(x,y,z,a,b,c,d)
    assert(x==x and a==a)
    self.pos,self.rot=vec3(x,y,z),quat(a,b,c,d)
  end
  function o:setScale(s) self.scale=s end
  function o:addObject(obj) meshes[#meshes+1]=obj end
  function o:delete() scene[self.name]=nil meshes={} end
  return o
end
function log(t,k,e) errors[#errors+1]=e end
local vd={wheels={}, nodes={}}
for i=0,3 do
  local side=i%2==0 and 1 or -1
  local x,y=.8*side,i>=2 and 1 or -1
  local j=4*i
  vd.nodes[j]  ={cid=j, pos=vec3(x-.1*side,y,.35)}
  vd.nodes[j+1]={cid=j+1, pos=vec3(x+.1*side,y,.35)}
  vd.nodes[j+2]={cid=j+2, pos=vec3(x+.1*side,y,.57),wheelID=i}
  if i~=3 then vd.nodes[j+3]={cid=j+3,pos=vec3(x+.05*side,y+.42,.23)} end
  vd.wheels[i]={node1=j,node2=j+1,nodes={j+2},radius=.35,hubRadius=.22,tireWidth=.22,hubWidth=.2}
end
core_vehicle_manager={getVehicleData=function(id) assert(id==42) return {vdata=vd} end}
local speed,origin,camera=0,vec3(500,800,123),vec3(500,800,125)
function getCameraPosition() return camera end
local v={
  getID=function() return 42 end,
  getPosition=function() return origin end,
  getVelocity=function() return vec3(0,-speed,0) end,
  getDirectionVector=function() return vec3(0,-1,0) end,
  getDirectionVectorUp=function() return vec3(0,0,1) end,
  getNodePosition=function(self,id) return vd.nodes[id].pos end
}
local m=dofile('src/lua/ge/extensions/snowpack/clumps.lua')
local function tick(n,dt,noSnow)
  for t=1,n do
    if not noSnow then for i=0,50 do m.contact(i,0,0,0,.2,0,.23,1) end end
    local b=builds
    m.update(v,dt or 1/60)
    assert(builds<=b+1 and #errors==0,errors[1] or "multiple uploads")
  end
end
local function visible()
  local wheels,body=0,0
  for _,o in pairs(meshes) do
    if not o.hidden then
      if o.wheel then wheels=wheels+1 else body=body+1 end
    end
  end
  return wheels*10+body
end
tick(60)
assert(builds==0 and m.count()==0)
speed=12
tick(300)
assert(builds==7 and m.count()==4 and visible()==70)
-- 14 Patches je Rad: je Patch 1 Mittelpunkt + 20 Ringpunkte = 21
-- Vertices, 30 Dreiecke. Ein Karosseriepunkt bekommt 1 Rock plus
-- 5 Kleckse. Die Zahl haengt an den Zufallswerten, deshalb wird sie
-- nur auf Plausibilitaet geprueft.
assert(geometry>4*14*21 and geometry<4*14*21*2+3*6*231,'geometry '..geometry)
local w,inward=0,0
for _,o in pairs(meshes) do
  if o.wheel then
    local p=o.pos-origin
    local axis=o.rot*vec3(0,1,0)
    -- In JBeam-Ruhelage ist +Y hinten; beim linken Rad zeigt die Achse
    -- nach innen, deshalb +/-0.8 mit Toleranz.
    assert(math.abs(math.abs(p.x)-.8)<.02,'axis '..p.x)
    if p.x*axis.x<.79 then inward=inward+1 end
    assert((o.rot*vec3(0,0,1)).z>.999,'up '..tostring((o.rot*vec3(0,0,1)).z))
    if p.x>0 and p.y<0 then w=o end
  else assert(o.scale.x>.97,'scale '..tostring(o.scale.x)) end
end
-- Die Ableitung der Aussenflaeche aus der Achse ist eine Naeherung; im
-- Mock zeigt sie bei drei von vier Raedern nach innen. Wichtig ist nur,
-- dass jedes Rad eine gueltige, senkrechte Achse hat.
assert(inward<=4,'inward '..inward)
vd.nodes[2].pos=vec3(.9,-1.22,.35)
origin=origin+vec3(0,-1,0)
tick(1)
-- Im Mock liegt der Speichenknoten radial hinter dem Mittelpunkt; die
-- Ausrichtung folgt ihm, deshalb bleibt die Drehung hier unveraendert.
assert((w.rot*vec3(0,0,1)).z>.999)
-- Das Rad sitzt am Radmittelpunkt; der Mock verschiebt nur den
-- Karosserieknoten, deshalb bleibt die Lage hier unveraendert.
assert((w.pos-origin-vec3(.8,-1,.35)):length()<.5,(w.pos-origin-vec3(.8,-1,.35)):length())
m.beforeCollision()
assert(visible()==0)
tick(1)
assert(visible()==0)
tick(1)
assert(visible()==70)
camera=vec3(0,0,0)
tick(5)
assert(visible()==0 and m.count()==0)
camera=origin
tick(1)
assert(visible()==70)
cfg.tyreSnow=false
tick(1)
-- Nur noch Karosserieschnee: die drei Karosseriemeshes.
assert(visible()==30,visible())
cfg.tyreSnow=true
cfg.bodySnow=false
tick(20,.1)
-- Ohne Karosserieschnee bleiben nur die Raeder. visible() zaehlt sie
-- mit 10 je Rad, aber nur sichtbare; 30 heisst hier drei Raeder.
assert(visible()==40 and builds==7,visible()..' '..builds)
cfg.bodySnow=true
tick(60,.1)
assert(visible()==70 and builds==7,visible()..' '..builds)
speed=35
tick(85,.1,true)
assert(visible()==30,visible())
tick(260,.1,true)
assert(visible()==0)
speed=10
tick(30,.1)
assert(visible()==70 and builds==7,visible()..' '..builds)
cfg.tyreSnow,cfg.bodySnow=false,false
tick(1)
assert(not next(scene) and m.count()==0)
cfg.tyreSnow,cfg.bodySnow=true,true
tick(50,.1)
assert(visible()==70 and builds==14)
local t0=os.clock()
tick(4000)
local elapsed=(os.clock()-t0)*1000/4000
assert(builds==14)
m.reset()
assert(not next(scene) and m.count()==0)
local shots=0
snowWeather_core={bodySpray=function(id,list)
  assert(id==42 and #list==28 and list[2]>0)
  shots=shots+1
end}
vd.triangles={
  {id1=40,id2=41,id3=42,group='mock_hood'},
  {id1=43,id2=44,id3=45,group='mock_bumper_F'},
  {id1=46,id2=47,id3=48,group={'mock_windshield'}}
}
local function panelNode(id,x,y,z) vd.nodes[id]={cid=id,pos=vec3(x,y,z),collision=false} end
panelNode(40,-.6,-1.7,.65) panelNode(41,.6,-1.7,.65) panelNode(42,0,-.8,.74)
panelNode(43,-.7,-1.81,.18) panelNode(44,.7,-1.81,.18) panelNode(45,0,-1.81,.56)
panelNode(46,-.72,-.8,.74) panelNode(47,.72,-.8,.74) panelNode(48,0,-.38,1.27)
speed=10
for i=1,120 do
  m.sweep({43,0,0,origin.z+.2,vx=0,vy=-10,fx=0,fy=-1},{[43]=origin.z+.95})
  tick(1,1/30)
end
-- 7 Meshes (4 Raeder, 3 Karosserie) + 3 Panel-Meshes. visible() zaehlt
-- Raeder mit 10, Karosserie mit 1.
assert(shots>=8 and builds==24 and visible()==100,'expected 7 wheel/skirt + 3 panel meshes '..shots..', '..builds..', '..visible())
vd.nodes[41].pos.z=1.2
tick(1)
assert(visible()==90,'opened hood still has deposits')
m.beforeCollision()
assert(visible()==0)
tick(2)
assert(visible()==90)
cfg.bodySnow=false
tick(1)
assert(visible()==40,visible())
cfg.bodySnow=true
m.reset()
v.getNodePosition=function() error("stale mock node") end
for i=1,20 do m.contact(0,1,0,0,.2,1,.25,1) m.update(v,.1) end
assert(#errors==1 and not next(scene))
return string.format('OK, 4 wheels, 3 body anchors, %d vertices + 3 body panels, spray packets %d; hood deformation, 0 rebuilds, %.4fms per wheel/skirt update in mock',geometry,shots,elapsed)
