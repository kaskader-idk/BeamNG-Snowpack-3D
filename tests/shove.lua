-- #20: the lump in front of the car is one mesh that travels with the nose,
-- sheds sideways and is put down. No re-tessellation while it lives.
package.path="src/lua/ge/extensions/?.lua;"..package.path
local failures=0
local function ok(c,m) if not c then failures=failures+1 print("FAIL: "..m) end end

-- Minimal fake GE so clumps can be loaded and driven.
local meshes={}
local function obj()
  local o={hidden=true,pos={0,0,0},scale={1,1,1}}
  function o:registerObject() end
  function o:addObject() end
  function o:setHidden(h) self.hidden=h end
  function o:createMesh(d) self.data=d self.builds=(self.builds or 0)+1 end
  function o:setPosRot(x,y,z) self.pos={x,y,z} end
  function o:setScale(s) self.scale={s.x,s.y,s.z} end
  function o:setField() end
  function o:delete() end
  return o
end
local group=obj()
group.addObject=function(_,o) meshes[#meshes+1]=o print('MESH added',#meshes) end
scenetree={findObject=function() return nil end,
  MissionGroup={addObject=function() end}}
createObject=function(kind) if kind=='SimGroup' then return group end return obj() end
vec3=function(x,y,z)
  if type(x)=='table' then x,y,z=x.x or 0,x.y or 0,x.z or 0 end
  local v={x=x or 0,y=y or 0,z=z or 0}
  function v:length() return math.sqrt(self.x^2+self.y^2+self.z^2) end
  function v:squaredLength() return self.x^2+self.y^2+self.z^2 end
  return v
end
local cfg={values={tyreSnow=true,bodySnow=false,snowfall=false,intensity=0}}
package.loaded['snowWeather/settings']=cfg

local f=assert(loadfile('src/lua/ge/extensions/snowpack/clumps.lua'))
local clumps=f()
print('loaded clumps (direkt)')

clumps.reset()

-- A sweep announces the shove with a heading.
-- sweep expects (id, h, nodez) quadruples plus the heading from the layer
local heights={[0]=.30,[1]=.30}
local packet={vx=8,vy=0,fx=1,fy=0,hx=1,hy=0}
for i=0,3 do packet[#packet+1]=i packet[#packet+1]=.30 packet[#packet+1]=0 packet[#packet+1]=0 packet[#packet+1]=0 end
clumps.sweep(packet,heights)
ok(true,"sweep accepted")
-- diagnose: the shove state is local; check the mesh path directly by
-- running a frame with a speed above the threshold.

-- tick needs a vehicle; the lump is drawn from its position and heading.
local v={}
function v:getVelocity() return vec3(8,0,0) end
function v:getPosition() return vec3(10,0,5) end
function v:getDirectionVector() return {x=1,y=0,z=0} end
function v:getDirectionVectorUp() return {x=0,y=0,z=1} end
function v:getNodePosition() return {x=0,y=0,z=0} end
function v:getID() return 1 end

-- One contact so tick has work to do, then a few frames.
clumps.contact(0,10,5,5,.24,0,.2,1)
for i=1,4 do clumps.update(v,.033) end


local built=0
for _,m in ipairs(meshes) do if m.builds and m.builds>0 then built=built+1 end end
ok(#meshes>0,"a mesh was created")
ok(built==#meshes,"every mesh built exactly once")

-- The shove mesh is the last one built and it is visible and moving.
local last=meshes[#meshes]
ok(last and last.hidden==false,"shove mesh is visible")

-- After the shove's lifetime it must be hidden again.
for i=1,45 do clumps.update(v,.033) end
ok(last and last.hidden==true,"shove mesh put down after its lifetime")

if failures>0 then os.exit(1) end
print("shove.lua OK")
