dofile(assert(os.getenv("BEAMNG_HOME"),"Set BEAMNG_HOME").."/lua/common/mathlib.lua")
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
assert(builds==7 and m.count()==4 and visible()==43)
assert(geometry==4*231+3*84)
local w
for _,o in pairs(meshes) do
  if o.wheel then
    local p=o.pos-origin
    local axis=o.rot*vec3(0,1,0)
    assert(math.abs(math.abs(p.x)-.8)<.001 and p.x*axis.x>.79)
    assert((o.rot*vec3(0,0,1)).z>.999)
    if p.x>0 and p.y<0 then w=o end
  else assert(o.scale.x>.97) end
end
vd.nodes[2].pos=vec3(.9,-1.22,.35)
origin=origin+vec3(0,-1,0)
tick(1)
assert((w.rot*vec3(0,0,1)).y<-.999)
assert((w.pos-origin-vec3(.8,-1,.35)):length()<.001)
m.beforeCollision()
assert(visible()==0)
tick(1)
assert(visible()==0)
tick(1)
assert(visible()==43)
camera=vec3(0,0,0)
tick(5)
assert(visible()==0 and m.count()==0)
camera=origin
tick(1)
assert(visible()==43)
cfg.tyreSnow=false
tick(1)
assert(visible()==3)
cfg.tyreSnow=true
cfg.bodySnow=false
tick(20,.1)
assert(visible()==40 and builds==7)
cfg.bodySnow=true
tick(60,.1)
assert(visible()==43 and builds==7)
speed=35
tick(85,.1,true)
assert(visible()==3)
tick(260,.1,true)
assert(visible()==0)
speed=10
tick(30,.1)
assert(visible()==43 and builds==7)
cfg.tyreSnow,cfg.bodySnow=false,false
tick(1)
assert(not next(scene) and m.count()==0)
cfg.tyreSnow,cfg.bodySnow=true,true
tick(50,.1)
assert(visible()==43 and builds==14)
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
assert(shots>=8 and builds==24 and visible()==73,'expected 7 wheel/skirt + 3 panel meshes '..shots..', '..builds..', '..visible())
vd.nodes[41].pos.z=1.2
tick(1)
assert(visible()==63,'opened hood still has deposits')
m.beforeCollision()
assert(visible()==0)
tick(2)
assert(visible()==63)
cfg.bodySnow=false
tick(1)
assert(visible()==40)
cfg.bodySnow=true
m.reset()
v.getNodePosition=function() error("stale mock node") end
for i=1,20 do m.contact(0,1,0,0,.2,1,.25,1) m.update(v,.1) end
assert(#errors==1 and not next(scene))
return string.format('OK, 4 wheels, 3 body anchors, 1176 vertices + 3 body panels, spray packets %d; hood deformation, 0 rebuilds, %.4fms per wheel/skirt update in mock',shots,elapsed)
