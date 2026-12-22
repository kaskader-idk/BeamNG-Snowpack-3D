-- One static mesh per batch, two material sections shared by all poles.
local M={}
local black,yellow='Snowpack3DPoleBlack','Snowpack3DPoleYellow'
local owned={}
local sides,radius=8,.032
local ring={}
for i=0,sides-1 do
  local a=i*math.pi*2/sides
  ring[i]={x=math.cos(a),y=math.sin(a)}
end

local function part(name,color)
  if not scenetree.findObject(name) then
    local m=createObject('Material')
    m.canSave=false
    m:setField('mapTo',0,name)
    m:setField('version',0,'1.5')
    m:setField('activeLayers',0,'1')
    m:setField('baseColorFactor',0,color)
    m:setField('metallicFactor',0,'0')
    m:setField('roughnessFactor',0,'.67')
    m:registerObject(name)
    owned[name]=m:getId()
  end
  return {material=name,verts={},normals={},uvs={},faces={}}
end

local function face(p,a,b,c)
  local f=p.faces
  f[#f+1]={v=a,n=a,u=a}
  f[#f+1]={v=b,n=b,u=b}
  f[#f+1]={v=c,n=c,u=c}
end

local function band(p,pos,lo,hi)
  local base=#p.verts
  for i=0,sides do
    local d=ring[i%sides]
    local x,y=pos.x+d.x*radius,pos.y+d.y*radius
    local k=base+2*i
    p.verts[k+1],p.verts[k+2]={x=x,y=y,z=pos.z+lo},{x=x,y=y,z=pos.z+hi}
    p.normals[k+1],p.normals[k+2]={x=d.x,y=d.y,z=0},{x=d.x,y=d.y,z=0}
    p.uvs[k+1],p.uvs[k+2]={u=i/sides,v=lo},{u=i/sides,v=hi}
    if i<sides then
      face(p,k,k+1,k+2)
      face(p,k+2,k+1,k+3)
    end
  end
end

local function cap(p,pos)
  local base=#p.verts
  for i=0,sides-1 do
    local d=ring[i]
    p.verts[base+i+1]={x=pos.x+d.x*radius,y=pos.y+d.y*radius,z=pos.z+2.10}
    p.normals[base+i+1]={x=0,y=0,z=1}
    p.uvs[base+i+1]={u=d.x,v=d.y}
    if i>=2 then face(p,base,base+i,base+i-1) end
  end
end

function M.create(points)
  if #points==0 then return end
  local dark=part(black,'.024 .021 .018 1')
  local bright=part(yellow,'1 .64 .012 1')
  for _,pos in ipairs(points) do
    -- Bury the base in the bank. The upper yellow band clears 1 m of snow.
    band(dark,pos,-.14,.42)
    band(bright,pos,.42,.84)
    band(dark,pos,.84,1.26)
    band(bright,pos,1.26,1.68)
    band(dark,pos,1.68,2.10)
    cap(dark,pos)
  end
  local o=createObject('ProceduralMesh')
  o:registerObject('')
  o.canSave=false
  o.decalSurface='0'
  o:setField('collisionType',0,'None')
  scenetree.MissionGroup:addObject(o.obj or o)
  o:createMesh({{dark,bright}})
  return o
end

-- The caller owns the batches and drops them before releasing materials.
function M.reset(full)
  if not full then return end
  for name,id in pairs(owned) do
    local m=scenetree.findObject(name)
    if m and m:getId()==id then m:delete() end
  end
  owned={}
end

return M
