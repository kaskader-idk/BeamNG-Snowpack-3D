-- Physical transfers, solver timing and rendered seams for #20.
package.path='src/lua/ge/extensions/?.lua;'..package.path
local f=require('snowpack/field')
local g=require('snowpack/granular')
local dirty,step,n={},f.step,f.n
local function near(a,b)
  assert(math.abs(a-b)<1e-8,string.format('%.10g vs %.10g',a,b))
end
local function flat() return 0,.80 end
local function reset(sample)
  f.reset()
  g.reset(sample)
  dirty={}
end
local function mass(sample)
  local v=0
  for key in pairs(dirty) do
    local t=assert(f.lookup(key))
    for p,dz in pairs(t.amount) do
      local x,y=(p-1)%(n+1),math.floor((p-1)/(n+1))
      local i,j=t.gx+x,t.gy+y
      local h,d=sample(i,j)
      local value,packed=f.column(i,j,h)
      near(value,dz)
      near(packed,t.packed and t.packed[p] or 0)
      if x<n and y<n then
        v=v+(value+packed)*d*step^2
      else
        local owner=f.lookup(f.key(math.floor(i/n),math.floor(j/n)))
        local q=(j-owner.gy)*(n+1)+(i-owner.gx)+1
        near(f.filtered(t,p,h,d),f.filtered(owner,q,h,d))
      end
    end
  end
  return v
end
local function pass(fps)
  reset(flat)
  local grabbed=0
  local function intercept(extra)
    grabbed=.01*extra
    return grabbed
  end
  local cut,placed,taken=f.press(-.72,-.72,0,.72,.72,0,.26,4000,0,dirty,5,false,.8,.8,intercept)
  assert(cut>placed and taken>0)
  near(taken,grabbed)
  near(mass(flat),-taken)
  near(g.land(-.02,.04,.5,taken,dirty),taken)
  near(mass(flat),0)
  local before=f.displacement(.48,.48,0)
  g.update(0,dirty)
  near(before,f.displacement(.48,.48,0))
  for i=1,fps*2 do g.update(1/fps,dirty) end
  local pending,volume=g.stats()
  assert(volume>.001 and pending<768)
  near(mass(flat),0)
  local after=f.displacement(.48,.48,0)
  assert(after>before and after<-.25,'rut before '..before..' after '..after)
  return volume,after
end
local m,v=pass(15)
local m2,v2=pass(60)
near(m,m2) near(v,v2)
-- The first transfer must happen at 1/60 s, including when a renderer
-- delivers two 1/120 s frames. No block may run twice in one tick.
local probes=0
local function counted() probes=probes+1 return flat() end
reset(counted)
g.land(2*step,2*step,1,.001,dirty)
probes=0
g.update(1/120,dirty)
assert(probes==0)
g.update(1/120,dirty)
local _,first=g.stats()
assert(first>0 and probes<=35,'missing 60 Hz flow or repeated pass')
g.update(1/60,dirty)
local _,second=g.stats()
assert(second>first,'missing second tick')
-- Fully covered blocks sleep without sampling the terrain. Leaving
-- the block releases it even when the wheels no longer stamp it.
reset(counted)
g.hold({1,-.8,-1.6,.12,2,.8,1.6,.12,fx=0,fy=1},{[1]=.8,[2]=.8})
g.land(2*step,2*step,1,.001,dirty)
probes=0
g.update(1/60,dirty)
assert(probes==0 and g.stats()==0,'resampled snow inside hull')
g.hold({1,-.8,-1.5,.12,2,.8,1.7,.12,fx=0,fy=1},{[1]=.8,[2]=.8})
g.land(2*step,2*step,1,.0001,dirty)
assert(g.stats()==0,'requeued an occupied block')
g.hold()
g.update(1/60,dirty)
local _,release=g.stats()
assert(release>0,'missed release of covered block')
-- A local drop spills onto lower, thinner snow without filling the void.
local function ledge(i,j)
  if i>3 or i< -3 or math.abs(j)>3 then return end
  if i<0 then return .29,.48 end
  return 0,.25
end
reset(ledge)
local landed=g.land(-step,0,1,.001,dirty)
near(landed,.001)
near(g.land(-step,0,-1,.0005,dirty),0)
near(g.land(10,10,1,.0005,dirty),0)
g.update(1/30,dirty)
assert(f.displacement(0,0,0)>0,'nothing reached the foot of the ledge')
for i=1,90 do g.update(1/30,dirty) end
near(mass(ledge),landed)
assert(f.displacement(-step,0,.29)>=-.38)
-- Truncate a long pause and bound the work set even for remote traffic.
reset(counted)
for i=1,900 do f.press(i*step,0,0,i*step,0,0,.2,3300,0,dirty) end
assert(g.stats()<=768)
probes=0
g.update(1/60,dirty)
local peak=probes
assert(peak>0 and peak<=18*35,'flow exceeded single step budget')
probes=0
g.update(9,dirty)
assert(g.stats()<=768 and probes<=8*18*35)
g.reset()
near(g.stats(),0)
return string.format('PASS 60 Hz, 15/60 FPS, diagonal cut, packed base, ledge, return, hull, seams. Flow %.5f m3, %d samples per busy tick',m,peak)
