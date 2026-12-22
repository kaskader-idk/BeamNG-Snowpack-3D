package.path='src/lua/ge/extensions/?.lua;'..package.path
local render=require('snowpack/polemesh')
local objects,id,uploads={},0,0
scenetree={
  findObject=function(name) return objects[name] end,
  MissionGroup={addObject=function(_,o) o.added=true end}
}
function createObject(kind)
  id=id+1
  local o={id=id}
  function o:getId() return self.id end
  function o:setField(name,index,value) assert(index==0) self[name]=value end
  function o:registerObject(name)
    if name~='' then
      assert(kind=='Material' and self.mapTo==name and not objects[name])
      objects[name]=self
      self.name=name
    end
  end
  function o:createMesh(lod)
    assert(kind=='ProceduralMesh' and self.added and not self.canSave)
    assert(self.collisionType=='None' and self.decalSurface=='0')
    assert(#lod==1 and #lod[1]==2)
    uploads=uploads+1
    self.parts=lod[1]
  end
  function o:delete() if self.name then objects[self.name]=nil end end
  return o
end

local points={{x=-418,y=375,z=26},{x=-392,y=377,z=28}}
assert(not render.create({}) and id==0)
local batch=render.create(points)
assert(id==3 and uploads==1)
local bands={{},{}}
local triangles=0
for index,p in ipairs(batch.parts) do
  local material=objects[p.material]
  assert(material and not material.canSave and material.baseColorFactor)
  assert(#p.verts==#p.normals and #p.verts==#p.uvs)
  for i,v in ipairs(p.verts) do
    local j=v.x< -400 and 1 or 2
    local pos=points[j]
    local r=math.sqrt((v.x-pos.x)^2+(v.y-pos.y)^2)
    assert(r>.02 and r<.05)
    local height=math.floor((v.z-pos.z)*100+.5)
    assert(height>=-14 and height<=210)
    if index==2 then
      assert(height==42 or height==84 or height==126 or height==168)
    end
    bands[j][height]=true
  end
  local function at(i)
    local f=p.faces[i]
    assert(f.v==f.u and f.v==f.n)
    return p.verts[f.v+1],p.normals[f.n+1]
  end
  for i=1,#p.faces,3 do
    local a,n=at(i)
    local b,c=at(i+1),at(i+2)
    local x,y,z=b.x-a.x,b.y-a.y,b.z-a.z
    local u,v,w=c.x-a.x,c.y-a.y,c.z-a.z
    assert((y*w-z*v)*n.x+(z*u-x*w)*n.y+(x*v-y*u)*n.z<0,'pole face winding')
    triangles=triangles+1
  end
end
for _,band in ipairs(bands) do
  assert(band[-14] and band[42] and band[84] and band[126] and band[168] and band[210])
end
assert(triangles<=100*#points)
batch:delete()
render.reset(false)
render.create(points):delete()
assert(id==4 and uploads==2,'materials must be reused')
local replaced=batch.parts[2].material
objects[replaced]={getId=function() return 99 end}
render.reset(true)
assert(objects[replaced] and not objects[batch.parts[1].material])
return 'PASS striped poles, winding, batching, material reuse and teardown'
