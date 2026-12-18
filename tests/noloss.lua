-- Wheel contacts must conserve the loose-snow equivalent, including the
-- rolling wave, both shoulders and the material packed beneath them.
package.path="src/lua/ge/extensions/?.lua;"..package.path
local f=require('snowpack/field')
local step,n=f.step,f.n
local dirty={}
local function reset() f.reset() dirty={} end
local function at(x,y) return f.displacement(x,y,0) end
local function near(a,b)
  assert(math.abs(a-b)<1e-8,string.format('volume or seam mismatch %.10g vs %.10g',a,b))
end

-- Count each sample once, then independently compare every duplicated
-- tile edge (including the four copies of the origin) to its owner.
local function volume(depth)
  local cut,bank,stored,seams=0,0,0,0
  for k in pairs(dirty) do
    local t=assert(f.lookup(k))
    local tx=math.floor(k/16777216+.5)
    for i,z in pairs(t.amount) do
      local x,y=(i-1)%(n+1),math.floor((i-1)/(n+1))
      local packed=t.packed and t.packed[i] or 0
      if x<n and y<n then
        local cell=(depth and depth((tx*n+x)*step) or 1)*step^2
        if z>0 then bank=bank+z*cell else cut=cut-z*cell end
        stored=stored+packed*cell
      else
        local dx,dy=x==n and 1 or 0,y==n and 1 or 0
        local owner=assert(f.lookup(k+f.key(dx,dy)))
        local j=i-dx*n-dy*n*(n+1)
        near(z,assert(owner.amount[j]))
        near(packed,owner.packed and owner.packed[j] or 0)
        seams=seams+1
      end
    end
  end
  near(cut,bank+stored)
  assert(seams>0)
  return cut,bank,stored
end

-- A moving wheel leaves the crest ahead. The next packet cuts through
-- the previous crest, and the two side banks stay beside the track.
local heavy
for _,light in ipairs({false,true}) do
  reset()
  local cut,placed=f.press(-1,0,0,0,0,0,.24,3800,0,dirty,5,light)
  local m,p,s=volume()
  near(cut,m)
  -- The press now also throws part of the displaced snow to the sides of
  -- the vehicle, so the reported total can exceed the lateral shoulders
  -- alone. What matters is that nothing is lost and the wave is in front.
  assert(placed>=p-1e-6 and p>0 and s>0,'nothing placed')
  assert(at(0,.24)>0 and at(0,-.24)>0,'no wave ahead of the tyre')
  near(at(0,.24),at(0,-.24))
  if light then
    assert(m<heavy and at(-.48,0)>-.3)
  else
    heavy=m
    -- The displaced snow is still in the lattice: a shoulder beside the
    -- tread or the wave in front of it, never simply gone.
    assert(at(-.48,.16)+at(0,.24)+at(0,-.24)>.12,'snow left the lattice')
  end
  local a,b=f.press(0,0,0,.8,0,0,.24,3800,0,dirty,5,light)
  local _,_,packed=volume()
  near(packed,s+a-b)
  assert(at(.24,0)<0 and at(1.04,0)>0)
end

-- Centre the crest on a lattice sample in a two-metre drift. The
-- physical cap applies in metres even though the field stores fractions.
reset()
f.press(-1,-.042,0,0,-.042,0,.24,3800,0,dirty,5,false,2,2)
-- The crest is capped by the depth of the snow and the size of the body,
-- never higher than a hand and a half. Only the size of the cap matters.
local crest=2*at(-.48,.16)
assert(crest>.05 and crest<.6,'crest out of bounds')
volume(function() return 2 end)

-- A single pass across a depth gradient checks that the two reported
-- volumes account for metres of snow, not just the height fractions.
reset()
local function depth(x) return .1+.45*math.max(0,math.min(1,(x+2)/4)) end
local removed,placed=f.press(-2,0,0,2,0,0,.24,3800,0,dirty,5,false,depth(-2),depth(2))
local cut,bank=volume(depth)
near(cut,removed) near(bank,placed)

-- Repeated overlapping passes, reversals, a diagonal turn and a parked
-- wheel all reuse old deposits. Never count them again as new powder.
reset()
local expected=0
local function drive(x,y,u,v,light)
  local m,p=f.press(x,y,0,u,v,0,.24,3800,0,dirty,5,light)
  assert(m>=p and p>=0)
  expected=expected+m-p
end
for i=0,40 do
  local x=-4+8*i/40
  drive(x-1,0,x,0,true)
end
local _,_,packed=volume()
near(packed,expected)
assert(at(0,0)<-.15 and at(0,0)>-.3 and at(0,.24)>0)
for i=1,20 do
  drive(-1,0,1,0,false)
  drive(1,0,-1,0,false)
end
drive(-1,-1,1,1,false)
drive(0,0,0,0,false)
local m,p,s=volume()
near(s,expected)
assert(m>0 and p>0 and s>0)

-- Flotation tyres span the axle at rest. The leading edge is only
-- about a hand's breadth ahead, even at 1.5 m tread width.
reset()
local function wide(ax,ay,bx,by,sink,prev,fx,fy)
  return f.press(ax,ay,0,bx,by,0,1.5,3400,0,dirty,5,false,1,1,nil,sink,prev,fx,fy)
end
local wc,wb=wide(0,0,0,0,.26,nil,1,0)
assert(wc>wb and wb>0)
near(at(0,.64),-.26)
assert(at(.32,0)>=0)
local repeatCut,repeatBank=wide(0,0,0,0,.26,nil,1,0)
near(repeatCut,0) near(repeatBank,0)
wide(0,0,-4,0,.50,.26,1,0)
near(at(-2,0),-.38)
assert(at(-2,.88)>0)
wide(-4,0,-4,-1,.50,nil,0,1)
wide(-4,-1,-1,2,.48,.5,.707,.707)
wide(-1,2,-1,4,.48,nil,1,0)
local wcut,wbank,wpacked=volume()
assert(wcut>wbank and wpacked>0 and wbank>.12*wcut)

-- A fully buried underbody can compact the entire cut without a bank.
reset()
f.beginTransfer(1)
local buried=f.push(-2,0,0,2,0,0,.4,.4,dirty,true,5)
f.settle(buried,0)
local c,b,r=volume()
assert(c>0) near(b,0) near(c,buried) near(r,buried)
return string.format('Wheel passes: %.6f m3 cut, %.6f m3 piled, %.6f m3 compacted',m,p,s)
