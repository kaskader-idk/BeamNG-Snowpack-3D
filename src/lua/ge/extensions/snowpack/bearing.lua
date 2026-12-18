-- Pressure/sinkage approximation for the deformable layer. Lengths in m,
-- support load in N. The same compacted height drives rendering and force.
local field = require('snowpack/field')
local M = {}
local min, max, sqrt = math.min, math.max, math.sqrt

local function finite(n)
  return type(n)=='number' and n > -1e7 and n < 1e7
end

function M.sample(meta,x,y,z,h,depth,width,load,slip,old,drag)
  if type(meta)~='table' or not (finite(meta[1]) and finite(meta[2]) and finite(meta[3]))
    or width<.05 or width>1.5 or depth<.006 or depth>4 or load<50 then return end
  local r,fx,fy=meta[1],meta[2],meta[3]
  if r<.10 or r>1.8 or math.abs(fx*fx+fy*fy-1)>.02 then return end
  -- Estimate the supporting footprint from tyre width and radius. These
  -- are tunable snow parameters, not the tyre's internal air pressure.
  local pressure=load/(width*r)
  local spin=min(1,max(0,(slip-.7)/6))
  local ratio=pressure/55000
  local sink=min(.985,.06+.83*ratio^.65+.24*spin*min(1,sqrt(ratio)))
  local sideX,sideY=-fy*width*.32,fx*width*.32
  local function at(a,b)
    return .5*field.displacement(a,b,h)
      +.25*(field.displacement(a+sideX,b+sideY,h)+field.displacement(a-sideX,b-sideY,h))
  end
  -- A wide tread can bridge a narrow rut. A deep pre-existing track
  -- cannot be filled again just by driving over it with a lighter car.
  local level=at(x,y)
  local top=depth*(1+level)
  if z>h+top+.025 or z<h-.22 then return end
  -- A spinning tyre first shears the surface, then settles into it.
  -- Never excavate an entire trench in mid-air at the onset of slip.
  local cushion=.47*(.025+.045*r)
  sink=min(sink,max(0,1-(z-h+cushion)/depth))
  local bed=min(top,depth*(1-sink))
  local dx,dy,gx,gy=0,0,0,0
  if old then
    dx,dy=x-old.x,y-old.y
    local d2=dx*dx+dy*dy
    if d2>.0025 and (h-old.z)^2<.49*d2 then
      gx,gy=(h-old.z)*dx/d2,(h-old.z)*dy/d2
    end
  end
  -- Sample just beyond the nose of our own contact patch. Measuring
  -- only the centre would see the last stamp at low speed/high FPS.
  local length=sqrt(dx*dx+dy*dy)
  local front=level
  if length>.005 then
    local lead=(.21+.5*width*math.abs(dx*fy-dy*fx)/length)/length
    front=at(x+dx*lead,y+dy*lead)
  end
  local cut=depth*max(0,sink+front)
  -- Less work per metre when a floating tread folds only a shallow
  -- layer. A thin residual film shares its load with native ground.
  local rolling=min(.52,.018*min(1,depth/.09)+(.06+.26*min(1,ratio)^1.5)*cut/r)
  local capacity=min(2.15,bed*26)
  return {sink=sink,fx=fx,fy=fy,bed=h+bed,gradeX=gx,gradeY=gy,
    rolling=rolling*drag, capacity=capacity}
end

return M
