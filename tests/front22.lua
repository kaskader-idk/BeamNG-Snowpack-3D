-- Moving bumper and sill deposits. Exercise the same world strip in
-- either gear, including the first frame after a stop or a teleport.
package.path="src/lua/ge/extensions/?.lua;"..package.path
package.loaded['snowpack/surface']={contact=function() return 0,1 end}
package.loaded['snowpack/powder']={factor=function() return 1 end}
local f=require('snowpack/field')
local b=require('snowpack/body')
local dirty, notes={},{}
local depth=.6
local function packet(x,y,sign,drift)
  return {1,x-.8,y+1.6,.16, 2,x+.8,y+1.6,.16,
          3,x-.8,y-1.6,.16, 4,x+.8,y-1.6,.16,
          fx=0,fy=1,vx=drift and sign*6 or 0,vy=drift and 0 or sign*6}
end
local function at(x,y) return f.displacement(x,y,0)*depth end
local function run(fps,sign)
  f.reset() b.reset() dirty={}
  local last,first,area,prev=0,0,0,0
  for j=0,fps do
    local y=sign*6*j/fps
    local _,_,q=b.receive(packet(0,y,sign),depth,dirty,j/fps,7)
    if j==0 then assert(q==0) end
    local _,placed=b.balance(7)
    assert(math.abs(placed-prev-q*6/fps)<1e-8,'force counted unplaced snow')
    prev,area=placed,area+q/fps
    last=at(0,y+sign*2.08)
    if j==1 then first=last end
  end
  local cut,placed,packed,wave=b.balance(7)
  notes[#notes+1]=string.format('%d FPS gear %d crest %.3f m, area %.3f m2',fps,sign,last,area)
  assert(last>.30 and last>first+.08 and wave>.30*cut,'front ridge failed to grow')
  assert(at(0,6*sign)<-.40,'underbody still full of snow')
  for side=-1,1,2 do
    assert(at(side*.88,6*sign)>-.20 and at(side*.96,6*sign)>.15,'gap outside sill')
  end
  assert(area>0 and wave>0 and cut>placed and math.abs(cut-placed-packed)<1e-6)
  for i=1,10 do
    local _,_,q=b.receive(packet(0,6*sign,0),depth,dirty,1+i*.1,7)
    assert(q==0)
  end
  local _,after=b.balance(7)
  assert(after==placed)
  assert(math.abs(last-at(0,sign*8.08))<1e-6,'stationary bumper altered ridge')
  local _,_,jump=b.receive(packet(0,80,sign),depth,dirty,2.1,7)
  assert(jump==0)
end
for _,fps in ipairs({5,15,60}) do run(fps,1) run(fps,-1) end
-- A small advance per tick must not be rounded to a standstill.
f.reset() b.reset() dirty={}
local pushes=0
for j=0,60 do
  local p=packet(0,j/60,1)
  p.vy=1
  local _,_,q=b.receive(p,depth,dirty,j/60,7)
  if q>0 then pushes=pushes+1 end
end
assert(pushes>=50,'slow bumper advances skipped: '..pushes)
for sign=-1,1,2 do
  f.reset() b.reset() dirty={}
  for j=0,15 do
    local _,_,q=b.receive(packet(sign*.4*j,0,sign,true),depth,dirty,j/15,7)
    if j>0 then assert(q>0,'no lateral resistance') end
  end
  assert(at(sign*7.28,0)>.18,'no snow piled on leading side in drift')
end
-- A V blade carries a continuous ridge over both wings. Sample near
-- the moving tip as well as over each wing, rather than only the peak.
for _,fps in ipairs({5,60}) do
  f.reset() b.reset() dirty={}
  for j=0,fps do
    local y=-6+12*j/fps
    local _,_,q=b.receive({-1,-1.6,y-1,.04,-2,0,y,.04,-3,1.6,y-1,.04,
      fx=0,fy=1,vx=0,vy=12},1,dirty,j/fps,7)
    if j>0 then assert(q>0,'no plough resistance') end
  end
  local low=math.huge
  for i=-16,16 do
    local x=i*.08
    low=math.min(low,f.displacement(x,6.84-math.abs(x)/1.6,0))
  end
  assert(low>.30 and f.displacement(0,6.6,0)>.30,'broken ridge on plough')
  notes[#notes+1]=string.format('%d FPS V-plough minimum %.3f m',fps,low)
end
return table.concat(notes,'\n')
