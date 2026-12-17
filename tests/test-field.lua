local f = fieldOverride or dofile("src/lua/ge/extensions/snowpack/field.lua")
local h,n,size=f.step,f.n,f.size
local fmt=string.format
local ceil,floor,abs,max,min,sqrt=math.ceil,math.floor,math.abs,math.max,math.min,math.sqrt
local report={}
local function line(s,...) report[#report+1]=fmt(s,...) end
local checks=0
local function check(b,s,...)
  checks=checks+1
  if not b then error(debug.traceback(fmt(s,...)),2) end
end
local function near(a,b,eps)
  check(abs(a-b)<=(eps or 1e-8),"%.10g != %.10g",a,b)
end
local function sample(gx,gy,z,tx,ty)
  tx=tx or floor(gx/n)
  ty=ty or floor(gy/n)
  local tile=f.lookup(f.key(tx,ty))
  if not tile then return 0 end
  return f.read(tile,(gy-ty*n)*(n+1)+gx-tx*n+1,z or 0)
end
local function press(ax,ay,bx,by,v)
  v=v or {}
  local dirty={}
  f.press(ax*h,ay*h,v.a or 0,bx*h,by*h,v.b or 0,v.w or 0.24,v.load or 3900,v.slip or 0,dirty)
  return dirty
end
local asym=0
local function checkSymmetry(ax,ay,bx,by,v)
  f.reset()
  local results={}
  local function walk(test)
    for y=min(ay,by)-10,max(ay,by)+10 do
      for x=min(ax,bx)-10,max(ax,bx)+10 do
        -- Reversing travel moves the crest to the other end. Compare
        -- the two passes in their own direction, including the shoulders.
        local k=test and f.key(ax+bx-x,ay+by-y) or f.key(x,y)
        local value=sample(x,y)
        if test then
          if abs(value-results[k])>1e-8 and min(value,results[k])>=0 then
            asym=asym+1
            line("shoulder differs %.6f vs %.6f @ (%d,%d) from (%d,%d) to (%d,%d)",value,results[k],x,y,ax,ay,bx,by)
          else near(value,results[k]) end
        else results[k]=value end
      end
    end
  end
  press(ax,ay,bx,by,v)
  walk(false)
  f.reset()
  press(bx,by,ax,ay,v)
  walk(true)
end
checkSymmetry(-48,0,10,0)
checkSymmetry(0,-48,0,10)
checkSymmetry(-42,-39,-9,6,{slip=3})
checkSymmetry(-42,-39,-42,-39)
line("Forward/reverse compression symmetry including diagonal and stationary sweeps passed. %d shoulder exceptions.",asym)
check(asym==0,"asymmetric shoulders")

f.reset()
near(f.now(),0)
near(f.count(),0)
near(f.looseness(-1,1,920),1)
for i=-50,50 do
  near(f.smooth(i/50)+f.smooth(1-i/50),1)
end
press(-20,0,20,0)
local first=sample(0,0)
local ridge=sample(0,3)
check(first<-.65 and first>-.85,"first %.5f",first)
local function checkResistance(gx,gy,remaining)
  local tile=f.lookup(f.key(0,0))
  local packed=assert(tile.packed[1+gy*(n+1)+gx])
  local loose=f.looseness(gx*h,gy*h,0)
  local cover=min(1,1+sample(gx,gy))
  check(packed>0 and loose>0 and loose<cover,"compacted snow must reduce loose cover")
  near(loose,cover/(1+.35*packed*remaining))
end
checkResistance(0,0,1)
checkResistance(0,3,1)
check(sample(0,1)<0 and sample(0,1)>first,"edge profile")
check(ridge>0 and ridge<.2,"ridge %.4f",ridge)
near(ridge,sample(0,-3))
near(sample(0,4),0)
local edgeAtEnd=sample(-20,3)
near(edgeAtEnd,ridge)
near(sample(-21,3),0)
check(sample(22,0)>0,"missing wave at the front of the tyre")
near(sample(24,0),0)
near(sample(-22,0),0)
press(20,0,-20,0)
local second=sample(0,0)
check(second<first,"repeat press not deeper")
for i=1,20 do press(-20,0,20,0) end
local limit=sample(0,0)
check(limit>=-.96 and limit<second,"20x press %.5f",limit)
near(sample(0,3),ridge)
for _,width in ipairs({.06,.11,.15,.25,.5,.7,1.3}) do
  for _,slip in ipairs({-10,0,0.6,2.1,10}) do
    f.reset()
    press(-20,0,20,0,{w=width,slip=slip})
    local spin=min(1,max(0,(abs(slip)-.6)/5))
    local r=min(.7,max(.11,width))*.5/h+spin*.44
    local maxDist=r+1.65+.8*spin
    for y=0,12 do
      local value=sample(0,y)
      near(value,sample(0,-y))
      if y<r+.4 then check(value<0,"%.3f slip %d y %d must be in rut",width,slip,y)
      elseif y>=maxDist then near(value,0)
      else check(value>=0,"%.3f slip %d y %d ridge",width,slip,y) end
    end
  end
end
f.reset()
press(0,0,0,0,{w=.24,load=700})
local light=sample(0,0)
check(light>first,"load ordering")
check(sample(3,0)>0 and sample(3,0)<ridge,"standing shoulder")
f.reset()
press(0,0,0,0,{w=.24,slip=5.6})
check(sample(0,0)<first,"slip")
near(sample(3,0),sample(0,3))
line("24cm / 3900N: first %.2f%%, second %.2f%%, 22nd %.2f%%, berm +%.2f%%. Contact extents for 35 width/slip combinations passed.",100*first,100*second,100*limit,100*ridge)
f.reset()
local maxLoose=0
for x=0,80 do
  for y=0,80 do
    local gx=-40.5+x/80
    local gy=-0.5+y/80
    f.reset()
    press(gx,gy,gx,gy,{w=.11,load=300,slip=0})
    maxLoose=max(maxLoose,f.looseness(gx*h,gy*h,0))
    check(maxLoose<1,"missing narrow tyre hit")
  end
end
line("6,561 sub-cell offsets of an 11 cm tyre at 300 N, minimum compression %.1f%%.",100*(1-maxLoose))

f.reset()
press(0,0,40,0,{a=100,b=101.2})
for x=0,40 do
  near(sample(x,0,100+x*.03),first)
  near(sample(x,0,100+x*.03+.59),0)
  near(f.looseness(x*h,0,100+x*.03+.59),1)
end
f.reset()
press(-40,-20,40,-20)
near(sample(0,-20),0)
near(sample(40,-20),first)
f.reset()
press(0,0,20,0,{a=0,b=2})
near(sample(0,0),0)
near(sample(10,0,1),0)
near(sample(20,0,2),first)
line("Z interpolation, bridge rejection and >5 m / >1.8 m jump cutoffs passed.")

f.reset()
local numEdges=0
for _,gx in ipairs({-4000,-80,-40,0,40,80,4000}) do
  for _,gy in ipairs({-120,-80,-40,0,40,80}) do
    local tx,ty=floor(gx/n),floor(gy/n)
    local dirty=press(gx-20,gy-20,gx+20,gy+20)
    check(dirty[f.key(tx,ty)] and dirty[f.key(tx-1,ty)] and dirty[f.key(tx,ty-1)] and dirty[f.key(tx-1,ty-1)],"all four tiles must be dirty")
    for ix=tx-1,tx do
      for iy=ty-1,ty do near(sample(gx,gy,0,ix,iy),first) end
    end
    for i=-10,10 do
      local dy=i<0 and ty-1 or ty
      local dx=i<0 and tx-1 or tx
      near(sample(gx,gy+i,0,tx-1,dy),sample(gx,gy+i,0,tx,dy))
      near(sample(gx+i,gy,0,dx,ty-1),sample(gx+i,gy,0,dx,ty))
      numEdges=numEdges+2
    end
  end
end
line("%d duplicate seam pairs spanning negative coordinates and four-tile corners passed.",numEdges)

f.reset()
press(-20,0,20,0)
f.advance(-2,20)
f.advance(0,20)
near(f.now(),0)
f.advance(5,20)
near(f.now(),.25)
near(sample(0,0),.75*first)
near(sample(0,3),.75*ridge)
checkResistance(0,0,.75)
f.advance(5,0)
near(f.now(),.75)
press(6,7,10,7)
f.advance(5,20)
near(f.now(),1)
near(sample(0,0),0)
near(sample(0,3),0)
near(sample(8,7),.75*first)
check(f.lookup(f.key(-1,-1))==nil,"expired tile")
f.advance(15,20)
near(sample(8,7),0)
line("Simulation clock, 10s minimum lifetime, paused/negative dt, linear fade and per-cell expiry passed.")

f.reset()
collectgarbage()
local base=collectgarbage("count")
local function fill(start,last)
  for k=start,last do
    press(k*n+10,8,k*n+30,32,{slip=4.5,w=.7})
    check(f.count()==min(384,k),"tile count %d (wrote %d)",f.count(),k)
  end
  collectgarbage()
  return (collectgarbage("count")-base)/1024
end
local firstMemory=fill(1,384)
press(n+5,5,n+15,5)
local secondMemory=fill(385,385)
check(f.lookup(f.key(1,0))~=nil,"retouched tile preserved")
check(f.lookup(f.key(2,0))==nil,"oldest not evicted")
local endMemory=fill(386,3840)
check(f.lookup(f.key(1,0))==nil,"oldest not evicted after churn")
check(endMemory<=firstMemory+1,"memory after churn %.1f (initial %.1f)",endMemory,firstMemory)
f.reset()
collectgarbage()
local resetMemory=(collectgarbage("count")-base)/1024
check(resetMemory<1,"memory after reset %.2f",resetMemory)
line("Cache 384 cap / 3840 scattered tyre sweeps: %.2f MiB full, %.2f after 1 eviction, %.2f after 3456 evictions, %.2f after reset.",firstMemory,secondMemory,endMemory,resetMemory)

-- A receding view still contains evicted old meshes until the GE refreshes them.
-- Revisit a partially evicted boundary to quantify the worst adjacent mismatch.
f.reset()
press(30,20,50,20)
for k=2,383 do press(k*n+10,10,k*n+20,10) end
press(55,20,65,20)
press(384*n+10,10,384*n+20,10)
local oldLeft=sample(40,20,0,0,0)
local oldRight=sample(40,20,0,1,0)
press(30,20,50,20)
local newLeft=sample(40,20,0,0,0)
local newRight=sample(40,20,0,1,0)
line("Partial eviction diagnostic: old left/right %.3f/%.3f, repeated %.3f/%.3f.",oldLeft,oldRight,newLeft,newRight)
near(oldLeft,oldRight)
near(newLeft,newRight)
for dx=-1,1 do
  for dy=-1,1 do
    if dx~=0 or dy~=0 then
      f.reset()
      local x0,y0=-n*3,-n*2
      local gx,gy=x0+(1+dx)*n*.5,y0+(1+dy)*n*.5
      press(gx,gy,gx,gy)
      local around={}
      local victim=f.key(-3,-2)
      for i=-4,-2 do
        for j=-3,-1 do
          local k=f.key(i,j)
          if k~=victim and f.lookup(k) then
            around[k]={i,j}
            local x,y=(i+.5)*n,(j+.5)*n
            press(x,y,x,y)
          end
        end
      end
      near(sample(gx,gy,0,-3,-2),first)
      for k,ij in pairs(around) do near(sample(gx,gy,0,unpack(ij)),first) end
      local dirty
      for k=f.count()+1,385 do dirty=press(k*n+10,100,k*n+20,100) end
      check(f.lookup(victim)==nil and dirty[victim],"victim %d not evicted",victim)
      for k,ij in pairs(around) do
        check(dirty[k],"neighbour %d not refreshed",k)
        near(sample(gx,gy,0,unpack(ij)),0)
        near(sample((ij[1]+.5)*n,(ij[2]+.5)*n),first)
      end
    end
  end
end
line("North/south/east/west and four diagonal eviction boundaries passed.")

f.reset()
for _,spacing in ipairs({1,2,4,8}) do
  f.reset()
  for i=0,31,spacing do press(i,0,i+spacing,0) end
  near(sample(16,3),ridge)
  near(sample(17,3),ridge)
  line("Short collinear segments, step=%d cells: centreline %.3f, berm at joint %.3f vs inside %.3f.",spacing,sample(16,0),sample(16,3),sample(17,3))
end
line("PASS: %d checks",checks)
return table.concat(report,"\n")
