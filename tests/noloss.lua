-- Issue #16: beim Fahren darf kein Schnee verschwinden. Was ein Rad
-- zusammendrueckt, muss als Rand liegen bleiben. Standalone-Test.
package.path="src/lua/ge/extensions/?.lua;"..package.path
local f=require('snowpack/field')
package.loaded['snowpack/surface']={contact=function() return 0,1 end}
package.loaded['snowpack/powder']={factor=function() return 1 end}
local dirty={}
local function at(x,y) return f.displacement(x,y,0) end
local function volume()
  local moved,placed,stored=0,0,0
  for k in pairs(dirty) do
    local t=f.lookup(k)
    if t then
      for i,value in pairs(t.amount) do
        local col,row=(i-1)%(f.n+1),math.floor((i-1)/(f.n+1))
        if col<f.n and row<f.n then
          if value>0 then placed=placed+value else moved=moved-value end
          stored=stored+(t.packed and t.packed[i] or 0)
        end
      end
    end
  end
  return moved*f.step^2,placed*f.step^2,stored*f.step^2
end
local function reset() f.reset() dirty={} end

-- Ein Rad, das die Feder haelt, darf nicht tiefer graben als der Schnee,
-- in dem es steht. Ohne Schwerkraft grub es weiter und der Rest verschwand.
reset()
local dug,filled=0,0
for i=0,40 do
  local x=-4+8*i/40
  local _,placed=f.press(x-1,0,0,x,0,0,.24,3800,0,dirty,5,true)
  filled=filled+(placed or 0)
end
local moved,placed,stored=volume()
assert(moved>0,'no rut at all')
assert(filled>0,'nothing pushed aside')
-- Was unter dem Rad fehlt, liegt als Rand daneben (oder ist gepackt).
assert(moved-placed-stored<.45*moved,
  string.format('%.3f m3 lost of %.3f',moved-placed-stored,moved))
local rut=at(0,0)
assert(rut<-.15 and rut>-.9,'rut '..rut)
assert(at(0,.5)>0 or at(0,-.5)>0,'no berm beside the rut')

-- Ein tiefes Fahrwerk schneidet wie ein Pflug. Der Schnitt muss als Wall
-- am Rand ankommen, nicht im Boden verschwinden.
reset()
f.beginTransfer(1)
local cut=f.push(-2,0,0,2,0,0,.4,.4,dirty,true,5)
f.settle(cut,0)
local cMoved,cPlaced=volume()
assert(cMoved>0)
assert(math.abs(cMoved-cut)<1e-6,string.format('%.4f cut vs %.4f in lattice',cut,cMoved))

-- Ohne Schwerkraft bleibt das alte Verhalten: ein Rad mit voller Last
-- drueckt so tief, wie es physikalisch kann, und der Rest geht in die
-- Raender des Pflug-Modells.
reset()
f.press(-2,0,0,2,0,0,.24,3800,0,dirty,5,false)
local rMoved,rPlaced=volume()
assert(rMoved>0)
-- Ohne Schwerkraft schaufelt auch ein reines Druecken die Seitenwaelle
-- auf, die vorher nur das Pflug-Modell kannte.
assert(rPlaced>0,'no berms from a heavy press')
f.reset()
package.loaded['snowpack/surface'],package.loaded['snowpack/powder']=nil,nil
return string.format('OK, %.3f m3 pressed, %.3f m3 pushed to the berms, rut %.0f cm',moved,filled,math.abs(rut)*100)
