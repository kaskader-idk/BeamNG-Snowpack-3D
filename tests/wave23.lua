-- The bumper and V-plough pass the same positions at different frame rates.
package.path="src/lua/ge/extensions/?.lua;"..package.path
package.loaded['snowpack/surface']={contact=function() return 0,1 end}
package.loaded['snowpack/powder']={factor=function() return 1 end}
local f=require('snowpack/field')
local b=require('snowpack/body')
local notes={}
local depth=.52
local function trial(blade,fps,speed)
  f.reset() b.reset()
  local dirty,crests,area={},{},0
  for j=0,fps do
    local y=speed*j/fps
    local p=blade and {-1,-1.6,y-1,.04,-2,0,y,.04,-3,1.6,y-1,.04}
                   or {1,-.8,y,.16, 2,.8,y,.16,3,-.8,y-3.2,.16,4,.8,y-3.2,.16}
    p.fx,p.fy,p.vx,p.vy=0,1,0,speed
    local _,_,q=b.receive(p,depth,dirty,j/fps,7)
    area=area+q*speed/fps
    if j>0 and (6*j)%fps==0 then
      local x=blade and .8 or 0
      local tip=blade and y-.5 or y
      local h=0
      for i=0,16 do
        h=math.max(h,depth*f.displacement(x,tip+i*f.step,0))
      end
      crests[#crests+1]=h
    end
  end
  local removed,placed,packed,wave=b.balance(7)
  assert(removed>=placed and wave>0 and packed>=0)
  assert(math.abs(placed-area)<1e-6,'resistance counted a substep twice')
  notes[#notes+1]=string.format('%s %d FPS at %.1f m/s: %.3f %.3f %.3f %.3f %.3f %.3f wave %.2f moved %.2f',blade and 'V' or 'B',fps,speed,crests[1],crests[2],crests[3],crests[4],crests[5],crests[6],wave,placed)
  return crests,wave
end
local worst=0
for _,blade in ipairs({false,true}) do
  for _,speed in ipairs({3,6,12}) do
    local ref,volume=trial(blade,60,speed)
    for _,fps in ipairs({18,30}) do
      local crests,wave=trial(blade,fps,speed)
      assert(math.abs(wave/volume-1)<.02,'wave volume depends on frame rate')
      for i=1,6 do
        assert(crests[i]>.10)
        worst=math.max(worst,math.abs(crests[i]-ref[i]))
      end
    end
  end
end
assert(worst<.012,'crest deviation '..worst)
notes[#notes+1]=string.format('PASS peak deviation vs 60 FPS %.2f cm',worst*100)
return table.concat(notes,'\n')
