-- Lua 5.1 kennt kein ffi, das BeamNG-mathlib braucht aber vec3/quat.
-- Ohne ffi nimmt es seinen reinen Lua-Weg. Lua merkt sich einen
-- Fehlversuch, deshalb liefert require('ffi') nur waehrend des Ladens nil.
local plainRequire=require
require=function(name)
  if name=='ffi' then return nil end
  return plainRequire(name)
end
dofile(assert(os.getenv("BEAMNG_HOME"),"Set BEAMNG_HOME").."/lua/common/mathlib.lua")
require=plainRequire
package.path='./src/lua/ge/extensions/?.lua;'..package.path
local reports={}
local function report(fmt,...) reports[#reports+1]=fmt:format(...) end
local floor,abs,max,min=math.floor,math.abs,math.max,math.min
local function eq(x,y) assert(x and y and abs(x-y)<1e-6,'got '..tostring(x)..' expected '..tostring(y)) end
local function flat() return 0 end
local function sky() end
local ground,roof=flat,sky
local probes,sea,wb=0,nil,nil
scenetree={
  findClassObjects=function(k)
    if k=='WaterPlane' and sea or k=='WaterBlock' and wb then return {k} end
    return {}
  end,
  findObject=function(name)
    if name=='WaterPlane' then return {getPosition=function()return vec3(0,0,sea) end} end
    if name=='WaterBlock' then return wb end
  end
}
function castRayStatic(p,d,reach)
  probes=probes+1
  local function at(v)
    if not v then return reach end
    local dist=(v-p.z)/d.z
    if dist<0 or dist>=reach then return reach end
    return dist
  end
  return min(at(ground(p.x,p.y)),at(roof(p.x,p.y)))
end
local S=require('snowpack/surface')
S.prepare(5)
local function sample(x0,y0,height)
  local b,p,c={},{},{}
  for j=0,8 do
    for i=0,8 do
      local h,m=S.probe(x0+i*.4,y0+j*.4,height or 0.6,4.75)
      b[j*9+i+1],p[j*9+i+1]=h,m*.15
    end
  end
  local misses=S.repair(b,p,c,8,.4,x0,y0,.15)
  local missing,wet,gaps=0,0,0
  for i=1,81 do
    if not b[i] then missing=missing+1 end
    if p[i]==0 then wet=wet+1 end
  end
  for i=1,64 do if not c[i] then gaps=gaps+1 end end
  assert(missing==misses)
  return b,p,c,missing,wet,gaps
end
local function intact(label,x0,y0,base)
  local b,p,c,missing,wet,gaps=sample(x0,y0)
  assert(missing==0 and wet==0 and gaps==0,('%s missing %s wet %s gaps %s'):format(label,missing,wet,gaps))
  for i=1,81 do
    eq(b[i],base(x0+((i-1)%9)*.4,y0+floor((i-1)/9)*.4))
    eq(p[i],0.15)
  end
end
intact('flat',-1.6,-1.6,flat)
assert(probes==162)
report('Flat surface: %d rays (no extra casts)',probes)
for _,kind in ipairs({'spike','rail','diag','hole','narrow cut','miss','beam'}) do
  local function slope(x,y) return x*0.15-y*0.10 end
  local function at(x,y) return x*x+y*y<.05 end
  ground=function(x,y)
    if kind=='spike' and at(x,y) then return 2.8 end
    if kind=='rail' and abs(x)<.1 then return 1.2+slope(x,y) end
    if kind=='diag' and abs(x+y)<.24 then return 1.0+slope(x,y) end
    if kind=='hole' and at(x,y) then return -1.7 end
    if kind=='narrow cut' and abs(y)<.1 then return -1.2+slope(x,y) end
    if kind=='miss' and at(x,y) then return nil end
    return slope(x,y)
  end
  roof=function(x,y) if kind=='beam' and abs(y)<.15 then return 0.8+slope(x,y) end end
  for _,ox in ipairs({-3.2,-1.6,0}) do
    for _,oy in ipairs({-3.2,-1.6,0}) do intact(kind,ox,oy,slope) end
  end
  report('Recovered %s across centre, edges and corners',kind)
end
ground,roof=flat,function(x,y) if x<=0.01 and y<=0.01 then return 6 end end
local b,p,c,missing,wet,gaps=sample(-1.6,-1.6)
eq(wet,25)
assert(not S.contact(-1,-1,0))
roof=function() return 2.9 end
local h,m=S.farProbe(-1,-1,0,25)
eq(h,2.9)
eq(m,1)
roof=function() return 6 end
eq(select(2,S.farProbe(8,3,0.5,50)),0)
roof=sky
report('Roof footprint 25/25, contact and elevated overpass mask correct')
ground=function(x,y) if x<0 then return .1 end end
b,p,c,missing,wet,gaps=sample(-1.6,-1.6)
eq(missing,45)
eq(gaps,40)
ground=function(x,y) return x<0 and 1 or 0 end
b,p,c,missing,wet,gaps=sample(-1.6,-1.6)
eq(gaps,8)
for i=1,9 do eq(b[(i-1)*9+4],1); eq(b[(i-1)*9+5],0) end
ground=function(x,y) return floor((x+y+.01)/.30)*.16 end
b,p,c,missing,wet,gaps=sample(-1.6,-1.6)
eq(gaps,0)
eq(missing,0)
for i=1,81 do eq(b[i],ground(-1.6+((i-1)%9)*.4,-1.6+floor((i-1)/9)*.4)) end
report('Preserved terrain cut, 1 m cliff and 16 cm diagonal stairs')
ground=flat
sea=.3
S.prepare(5)
b,p,c,missing,wet,gaps=sample(-1.6,-1.6)
eq(wet,81)
eq(select(2,S.farProbe(1,1,1,30)),0)
sea=nil
wb={getPosition=function() return vec3(0,0,.1) end,getWorldBox=function()
  return {minExtents=vec3(-1,-1,-1),maxExtents=vec3(1,1,1)}
end}
S.prepare(5)
ground=function(x,y) if x*x+y*y<0.015 then return 2 end return 0 end
b,p,c,missing,wet,gaps=sample(-1.6,-1.6)
eq(wet,25)
eq(p[41],0)
wb=nil
map={findClosestRoad=function(p) return 'a','b',abs(p.x) end,
     getMap=function() return {nodes={a={radius=3},b={radius=3}}} end}
S.prepare(0)
b,p,c,missing,wet,gaps=sample(-1.6,-1.6)
eq(wet,81)
eq(select(2,S.farProbe(0,0,1,30)),0)
S.prepare(3)
eq(select(2,S.farProbe(0,0,1,30)),0.25)
eq(select(2,S.farProbe(5,0,1,30)),1)
report('Protected cleared road, snow stages, sea and lake while repairing posts')
S.prepare(5)
map=nil
for _,s in ipairs({-.40,-.2,0,.2,.4}) do
  ground=function(x,y)return s*x end
  for dist=15,100,1.6 do
    local h,m=S.farProbe(dist,0,.55,dist)
    eq(h,s*dist)
    eq(m,1)
  end
end
report('Far probes 15–100m on -40 to +40 percent grades OK')
return table.concat(reports,'\n')
