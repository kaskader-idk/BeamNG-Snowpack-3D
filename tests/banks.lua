-- Crossed V-plough passes, including diagonal tile joins and the ends
-- where the first and last vehicle packets used to leave a square edge.
package.path="src/lua/ge/extensions/?.lua;"..package.path
package.loaded['snowpack/surface']={contact=function() return 0,1 end}
package.loaded['snowpack/powder']={factor=function() return 1 end}
local f=require('snowpack/field')
local b=require('snowpack/body')
local step,n=f.step,f.n
local abs,max=math.abs,math.max
local notes,dirty={},{}
local function pass(fps,angle,id)
  local x,y=math.cos(angle),math.sin(angle)
  local t0=os.clock()
  for j=0,fps do
    local s=-6+j*12/fps
    b.receive({-1,x*(s-1)-y*1.6,y*(s-1)+x*1.6,.04,-2,x*s,y*s,.04,
      -3,x*(s-1)+y*1.6,y*(s-1)-x*1.6,.04,fx=x,fy=y,vx=12*x,vy=12*y},
      1,dirty,j/fps,id)
  end
  return (os.clock()-t0)*1000
end
local function at(x,y) return f.displacement(x*step,y*step,0) end
local function inspect(name,duration)
  local seams,balance=0,0
  local peak,wall,bend,cap=0,0,0,0
  for k in pairs(dirty) do
    local t=f.lookup(k)
    if t then
      local tx=math.floor(k/16777216+.5)
      local ty=k-f.key(tx,0)
      for i,z in pairs(t.amount) do
        local col,row=(i-1)%(n+1),math.floor((i-1)/(n+1))
        local x,y=tx*n+col,ty*n+row
        local packed=t.packed and t.packed[i] or 0
        if col==n or row==n then
          local dx,dy=col==n and 1 or 0,row==n and 1 or 0
          local other=assert(f.lookup(k+f.key(dx,dy)))
          local j=i-dx*n-dy*n*(n+1)
          assert(abs(z-other.amount[j])<1e-9 and abs(packed-(other.packed and other.packed[j] or 0))<1e-9,name..' seam')
          seams=seams+1
        else
          balance=balance+z+packed
          local a,c,d,e=at(x-1,y),at(x+1,y),at(x,y-1),at(x,y+1)
          local u=max(z,0)
          peak=max(peak,abs(u-max(0,a)),abs(u-max(0,c)),abs(u-max(0,d)),abs(u-max(0,e)))
          wall=max(wall,abs(z-a),abs(z-c),abs(z-d),abs(z-e))
          bend=max(bend,abs(a+c-2*z),abs(d+e-2*z))
          cap=max(cap,z)
        end
      end
    end
  end
  assert(seams>0 and abs(balance)*step*step<1e-6)
  -- The initial one-metre fixture had 46 cm steps at abrupt ends and up
  -- to 92 cm along crossed cuts. Keep the bevel resolved across 8 cm cells.
  assert(peak<.30 and wall<.37 and bend<.37,name..' sharp shoulder')
  assert(cap>.28 and cap<=.380001,name..' unexpected crest')
  notes[#notes+1]=string.format('%s: peak step %.3f, wall step %.3f, bend %.3f, cap %.3f, %d seams (%.1f ms)',name,peak,wall,bend,cap,seams,duration)
end
for _,fps in ipairs({5,15,60}) do
  for _,angle in ipairs({0,.413,math.pi/4}) do
    dirty={}
    f.reset() b.reset()
    local name=string.format('%d FPS %.2f',fps,angle)
    inspect(name,pass(fps,angle,1))
    inspect(name..' cross',pass(fps,angle+math.pi/2,2))
  end
end
-- With equal snow per metre, a single bank and many short overlapping
-- deposits must share the same rounded tips and continuous centre line.
local function ridge(packets)
  f.reset()
  local dx=4/packets
  for j=1,packets do
    local x=-2+dx*j
    f.bank(x-dx,0,0,x,0,0,.7,dx,.38,{})
  end
  local row={}
  for x=-32,32 do row[x]=at(x,0) end
  assert(math.abs(row[25]-.19)<1e-8 and row[30]>0 and row[31]==0)
  for x=1,32 do
    assert(row[x]<=row[x-1]+1e-8 and row[x-1]-row[x]<.055)
  end
  return row
end
local long,short=ridge(1),ridge(100)
for x=-32,32 do assert(abs(long[x]-short[x])<1e-8,'bank changed at packet join') end
return table.concat(notes,'\n')
