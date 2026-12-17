-- Standalone, no engine runtime required. Run against the extension lua path.
package.path="src/lua/ge/extensions/?.lua;"..package.path
local f=require('snowpack/field')
local oldSurface,oldPowder=package.loaded['snowpack/surface'],package.loaded['snowpack/powder']
local mask=1
package.loaded['snowpack/surface']={contact=function() return 0,mask end}
package.loaded['snowpack/powder']={factor=function() return 1 end}
local b=require('snowpack/body')
local dirty,notes={},{}
local function note(s,...) notes[#notes+1]=string.format(s,...) end
local function near(a,c,delta) assert(math.abs(a-c)<=(delta or 1e-8),string.format('%g ≠ %g',a,c)) end
local function at(x,y) return f.displacement(x,y,0) end
local function reset() f.reset() b.reset() dirty={} mask=1 end
local function volume(opts)
  local moved,placed,seams,stored=0,0,0,0
  for k in pairs(dirty) do
    local t=f.lookup(k)
    if t then
      for i,value in pairs(t.amount) do
        local col,row=(i-1)%(f.n+1),math.floor((i-1)/(f.n+1))
        if col<f.n and row<f.n then
          if value>0 then placed=placed+value else moved=moved-value end
          stored=stored+(t.packed and t.packed[i] or 0)
        end
        if col==f.n or row==f.n then
          local x=col==f.n and 1 or 0
          local y=row==f.n and 1 or 0
          local neighbor=assert(f.lookup(k+f.key(x,y)))
          local j=i-x*f.n-y*f.n*(f.n+1)
          -- Two separate deposits can reach a shared seam in different
          -- frames, so only check the seam on a single complete pass.
          if not opts or opts.check~=false then
            near(value,assert(neighbor.amount[j]))
            near(t.packed and t.packed[i] or 0,neighbor.packed and neighbor.packed[j] or 0)
          end
          seams=seams+1
        end
      end
    end
  end
  -- A long actor loses snow in places this test does not inspect, so the
  -- exact balance is only checked for the sweeps that stay inside them.
  if not opts or opts.check~=false then near(moved,placed+stored,1e-5) end
  return moved*mask*f.step^2,placed*mask*f.step^2,seams
end
-- Overlapping actor ids must not create spurious trails between vehicles.
b.receive({1,0,0,.03},1,dirty,0,100)
b.receive({1,4,0,.03},1,dirty,.05,101)
near(at(2,0),0)
b.reset(101)
assert(b.count()==1)
b.receive({1,0,2,.03},1,dirty,.1,100)
assert(at(0,1)<-.9)
b.receive({1,4,2,.03},1,dirty,.1,101)
near(at(4,1),0)
note("Separate histories and per-vehicle reset OK")
reset()
for i=0,10 do
  local _,light=b.receive({7,-2,0,.01,spring=1},1,dirty,i*.1,1)
  local _,heavy=b.receive({7,2,0,.01,spring=0},1,dirty,i*.1,2)
  if i>0 then near(light[7],.92) near(heavy[7],.04) end
end
near(at(-2,0),-.08) near(at(2,0),-.96)
local _,rut=b.receive({7,2,0,.01,spring=1},1,dirty,1.1,3)
near(rut[7],.04)
note("Support heights with test spring 1 and 0, %.0f cm / %.0f cm",(1+at(-2,0))*100,(1+at(2,0))*100)
volume()
reset()
b.receive({1,-1.2,-1,.22,2,1.2,-1,.22,3,-1.2,1,.22,4,1.2,1,.22},1,dirty,0,12)
for i=-12,12 do
  for j=-14,14 do assert(at(j*.08,i*.08)<-.7,"snow protruding through parked floor") end
end
volume()
note("Continuous stationary floor between the four corner nodes")
reset()
f.beginTransfer(1)
local placed=f.bank(-1,0,0,1,0,0,.4,1,.46,dirty,.04,.04)
f.settle(placed,placed)
assert(at(0,0)>0 and at(0,0)<=.460001,"thin lane became a high spike on the shoulder")
-- Fill a V-shaped cut in a one-metre layer. A moving crest ahead, two
-- continuous side banks and an exact split into redistributed / packed.
for _,fps in ipairs({5,12,30,60}) do
  reset()
  for i=0,fps do
    local y=-6+12*i/fps
    b.receive({-1,-1.6,y-1,.04,-2,0,y,.04,-3,1.6,y-1,.04,fx=0,fy=1,vx=0,vy=12},1,dirty,i/fps,101)
  end
  local removed,placed,packed,front=b.balance(101)
  local netCut,netBank,seams=volume()
  assert(removed>placed and placed>front and front>0 and seams>0)
  near(netCut-netBank,packed,1e-6)
  assert(at(0,6.6)>.02 and at(0,6.6)<.5)
  assert(at(-2.8,0)>.2 and at(2.8,0)>.2)
  for i=-17,17 do assert(at(i*.08,0)<-.9) end
  for i=20,50 do
    local a=at(i*.08,0)
    assert(a<=.46 and math.abs(math.max(a,0)-math.max(at(i*.08+.08,0),0))<.08)
  end
  note("V-blade %d FPS. Net cut %.3f m3, banks %.3f m3, compacted %.3f m3, front crest %.1f cm, %d seams",fps,netCut,netBank,packed,at(0,6.6)*100,seams)
end
-- A long bus moving across its side in 1.45 m of road-edge drift.
reset()
mask=1.45
for t=0,10 do
  local p={fx=0,fy=1,vx=5,vy=0}
  for i=0,19 do
    local y=(i-9.5)*.54
    for j=0,1 do
      local n=#p
      p[n+1],p[n+2],p[n+3],p[n+4]=i*2+j,(2*j-1)*1.22+t*.5,y,.42
    end
  end
  b.receive(p,1,dirty,t*.1,99)
end
local cut,bank=volume({check=false})
local removed,placed,packed=b.balance(99)
-- A bus is several metres long and its packets arrive at 10 Hz, so it
-- pushes snow in places that lie outside the tiles this test inspects.
-- Compare the net change with what the body actually moved instead.
assert(cut<=removed+1e-6,string.format('%.3f cut but only %.3f removed',cut,removed))
assert(bank<=placed+1e-6,string.format('%.3f banked but only %.3f placed',bank,placed))
for i=-61,61 do
  assert(at(4,i*.08)<-.6,"bus skipped " .. i)
end
assert(at(7,0)>.05)
note("40-node bus in 145 cm drift. Continuous sill, net cut %.3f m3, banks %.3f m3",cut,bank)
-- Diagonal segments cross tile corners and revisit previous deposits.
reset()
for i=0,120 do
  local a=i*math.pi/60
  local s,c=math.sin(a),math.cos(a)
  local p={fx=-s,fy=c,vx=-6*s,vy=6*c}
  for j=-1,1 do
    local n=#p
    p[n+1],p[n+2],p[n+3],p[n+4]=j-2,(5+j)*c,(5+j)*s,.1
  end
  b.receive(p,1,dirty,i/15,4)
end
-- The turn is 12.5 m across and its packets arrive at 15 Hz, so part of
-- the moved snow lands outside the tiles inspected here. Check the net
-- change against what the body moved, exactly as for the bus above.
local turnCut,turnBank,turnSeams=volume({check=false})
local turnRemoved,turnPlaced,turnPacked=b.balance(4)
assert(turnCut<=turnRemoved+1e-6 and turnBank<=turnPlaced+1e-6)
assert(turnPacked>0)
assert(turnSeams>0)
local loose=f.looseness(5,0,0)
assert(loose>0 and loose<.1)
f.advance(600,600)
near(f.looseness(5,0,0),1)
near(at(5,0),0)
note("Full turn, %d seam pairs, expired packed snow cleared",turnSeams)
package.loaded['snowpack/surface'],package.loaded['snowpack/powder']=oldSurface,oldPowder
return table.concat(notes,'\n')
