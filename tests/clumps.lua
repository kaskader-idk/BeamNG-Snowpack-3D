dofile('tools/test-mathlib.lua')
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
    self.vertices=t[1][1].verts
    self.wheel=#self.vertices==14*21
    -- A bonnet can contain fourteen patches too. Its local origin is
    -- a corner of the panel, not the centre of a 35 cm wheel.
    for k=1,#self.vertices,21 do
      local v=self.vertices[k]
      if v.y<=0 or v.y>.17 or v.x^2+v.z^2>.35^2 then self.wheel=false end
    end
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
local initialGeometry=geometry
assert(initialGeometry==(4*14+3*6)*21)
local w
local patterns={}
for _,o in pairs(meshes) do
  if o.wheel then
    local start=o.vertices[1]
    local signature=string.format('%.4f:%.4f',start.x,start.z)
    assert(not patterns[signature],'identical deposits on different wheels')
    patterns[signature]=true
    for k=1,#o.vertices,21 do
      local centre=o.vertices[k]
      assert(centre.y>0 and centre.x^2+centre.z^2<.35^2,'patch outside wheel')
    end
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
assert(shots>=8 and builds==24 and visible()==46,'expected 7 wheel/skirt + 3 panel meshes '..shots..', '..builds..', '..visible())
vd.nodes[41].pos.z=1.2
tick(1)
assert(visible()==45,'opened hood still has deposits')
m.beforeCollision()
assert(visible()==0)
tick(2)
assert(visible()==45)
cfg.bodySnow=false
tick(1)
assert(visible()==40)
cfg.bodySnow=true
m.reset()
-- Infer deposition from the actual mesh transforms. Start with a dry
-- stationary car under light snowfall, then switch off the source.
local pose=quat(0,0,0,1)
v.getDirectionVector=function() return pose*vec3(0,-1,0) end
v.getDirectionVectorUp=function() return pose*vec3(0,0,1) end
v.getNodePosition=function(_,id) return pose*vd.nodes[id].pos end
vd.nodes[41].pos.z=.65
local glass=table.remove(vd.triangles)
local function prime()
  m.reset()
  pose=quat(0,0,0,1)
  speed=0
  cfg.tyreSnow,cfg.snowfall,cfg.bodyMelt=false,true,false
  cfg.intensity,cfg.bodyBuildSpeed=1,4
  tick(60,.1)
  cfg.snowfall=false
  tick(3,.1,true)
end
local function coat(id)
  local base=vd.nodes[id].pos
  for _,o in pairs(meshes) do
    if not o.hidden then
      local offset=pose:inversed()*(o.pos-origin)-base
      if offset:squaredLength()<.2^2 then
        if id==43 then return .78-offset.y/.072 end
        return .78+(offset.z-.1*offset.y)/.043,-offset.y
      end
    end
  end
  return 0,0
end
local function pitch(x)
  pose=quatFromAxisAngle(vec3(1,0,0),x)
  if (pose*vec3(0,1,0)).z*x<0 then pose=pose:inversed() end
end
prime()
local initial=coat(40)
assert(math.abs(initial-.432)<1e-4 and math.abs(coat(43)-initial)<1e-4)
pitch(-.31)
tick(60,1/30,true)
assert(math.abs(coat(43)-initial)<1e-4,'transferred uphill')
local first
for _,fps in ipairs({8,15,30,60}) do
  prime()
  local n=builds
  pitch(.31)
  tick(2*fps,1/fps,true)
  local hood,shift=coat(40)
  local nose=coat(43)
  assert(hood<initial-.10 and shift>.025 and nose>initial+.10,'no downhill transfer')
  assert(builds==n and (not first or math.abs(nose-first)<.008),'frame-dependent arrival')
  first=first or nose
  local loss=(initial-hood)*.043*.6*math.sqrt(.9^2+.09^2)
  local caught=(nose-initial)*.072*.7*.38
  assert(caught<=loss+1e-6 and caught>loss*.88,'created or lost snow between panels')
  tick(1,0,true)
  assert(math.abs(coat(43)-nose)<1e-5,'transfer continued in pause')
end
prime()
speed=10
tick(18,.05,true)
for i=1,20 do speed=10-i*.5 tick(1,.05,true) end
tick(10,.05,true)
assert(coat(43)>initial+.08,'braking did not move snow forward')
prime()
cfg.bodyMelt,cfg.bodyMeltSpeed=true,3
tick(80,.05,true)
assert(coat(43)>initial,'wet snow stuck on sloped bonnet')
prime()
vd.nodes[42].pos.z=1.6
pitch(.31)
tick(30,.05,true)
assert(coat(40)==0 and math.abs(coat(43)-initial)<1e-4,'hinged panel fed bumper')
vd.nodes[42].pos.z=.74
vd.nodes[43].pos.y,vd.nodes[44].pos.y,vd.nodes[45].pos.y=-2.85,-2.85,-2.85
prime()
pitch(.31)
tick(30,.05,true)
assert(math.abs(coat(43)-initial)<1e-4,'crossed a gap between disconnected panels')
vd.triangles[3]=glass
vd.nodes[43].pos.y,vd.nodes[44].pos.y,vd.nodes[45].pos.y=-1.81,-1.81,-1.81
prime()
assert(coat(40)>initial+.01,'windscreen did not drain to hood')
m.reset()
-- Two equal halves share a raised centre seam. Only the outer edges
-- taper below the panel. No second upload as the cover thickens.
panelNode(50,0,-2.25,.65) panelNode(51,0,-.55,.65)
panelNode(52,-1.35,-1.3,.65) panelNode(53,1.35,-1.3,.65)
vd.triangles={
  {id1=50,id2=51,id3=52,group='mock_hood'},
  {id1=50,id2=51,id3=53,group='mock_hood'}
}
prime()
assert(#meshes==1 and #meshes[1].vertices<=26*21,'bonnet vertex budget')
local left,right,seam=0,0,0
for _,pt in ipairs(meshes[1].vertices) do
  if pt.x<0 then left=left+1
  elseif pt.x>0 then right=right+1
  elseif pt.y>.001 and pt.y<1.699 then
    seam=seam+1
    assert(pt.z>0,'valley between adjacent triangles')
  else assert(pt.z<0,'floating perimeter') end
end
assert(left==right and left>0 and seam==15,'uneven or duplicated bonnet seam')
local uploads,level=builds,meshes[1].pos.z
cfg.snowfall=true
tick(9,.1)
assert(meshes[1].pos.z>level and builds==uploads,'growth rebuilt the panel')
level=meshes[1].pos.z
tick(10,0)
assert(meshes[1].pos.z==level,'growth while paused')
m.reset()
speed=10
cfg.tyreSnow=true
v.getNodePosition=function() error("stale mock node") end
for i=1,20 do m.contact(0,1,0,0,.2,1,.25,1) m.update(v,.1) end
assert(#errors==1 and not next(scene))
return string.format('OK, 4 wheels, 3 body anchors, %d vertices + 3 body panels, spray packets %d; hood deformation, braking, melt, glass to hood and hood to bumper at 8-60 FPS (bumper %.3f to %.3f), 0 rebuilds, %.4fms per wheel/skirt update in mock',initialGeometry,shots,initial,first,elapsed)
