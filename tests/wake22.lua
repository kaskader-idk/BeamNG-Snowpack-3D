-- Section through the two banks of a freshly cut track. The sill holds
-- the snow out until the tail has cleared the section.
package.path='src/lua/ge/extensions/?.lua;'..package.path
local f=require('snowpack/field')
local g=require('snowpack/granular')
local function trial(fps,sign)
  local d,step,dirty=.60,f.step,{}
  local function at(i,j) return d*(1+f.column(i,j,0)) end
  local function sum()
    local v=0
    for j=-36,36 do for i=-32,32 do v=v+(at(i,j)-d)*step^2 end end
    return v
  end
  local function protect(y)
    g.hold({1,-.8,y-1.6,.12,2,.8,y+1.6,.12,fx=0,fy=sign},{[1]=d,[2]=d})
  end
  f.reset()
  g.reset(function() return 0,d end)
  protect(0)
  for j=-20,20 do
    for i=-10,10 do f.setColumn(i,j,0,-.8,dirty) end
    for k=-1,1,2 do g.land(k*11*step,j*step,1,.20*step^2,dirty) end
  end
  local volume=sum()
  for i=1,fps do protect(0) g.update(1/fps,dirty) end
  local before=at(11,0)-at(10,0)
  assert(before>.48 and math.abs(at(10,0)-.12)<1e-6,'flow through sill')
  protect(sign*5)
  g.update(0,dirty)
  assert(before==at(11,0)-at(10,0),'moved while paused')
  for i=1,2*fps do g.update(1/fps,dirty) end
  local after=0
  for i=-17,16 do after=math.max(after,math.abs(at(i+1,0)-at(i,0))) end
  assert(at(10,0)>.27 and at(-10,0)>.27 and at(0,0)<.20,'wake did not settle on both sides')
  assert(after<before*.4,'steep bank in wake')
  assert(math.abs(volume-sum())<1e-7,'lost volume after collapse')
  return before,after
end
local before,after=trial(15,-1)
local _,fast=trial(60,1)
assert(math.abs(fast-after)<1e-7)
return string.format('PASS wake, 15/60 FPS, max side step %.1f -> %.1f cm after release, volume preserved',100*before,100*after)
