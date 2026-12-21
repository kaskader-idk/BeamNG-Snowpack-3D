-- Pressure/sinkage approximation for the deformable layer. Lengths in m,
-- support load in N. The same compacted height drives rendering and force.
local field = require('snowpack/field')
local M = {}
local min, max, sqrt = math.min, math.max, math.sqrt

local function finite(n)
  return type(n)=='number' and n > -1e7 and n < 1e7
end

-- Hold only the fraction of the footprint churned by the tread. The
-- actual rut and snow budget stay in the field. Integrate the competing
-- rates exactly so a spinning wheel digs at the same rate at 5 or 60 FPS.
local function churn(old,dt,length,r,spin)
  if not old or spin<=0 then return 0 end
  local prior=finite(old.dig) and max(0,min(1,old.dig)) or 0
  if not finite(dt) or dt<=0 then return prior end
  if dt>.32 then return 0 end
  local shear=1.6*spin*dt
  -- The GE contact position is held between stamps. Count the travel
  -- when a new stamp crosses its threshold, never once per report.
  local exchange=length>.025 and length/(.14+.24*r) or 0
  local rate=shear+exchange+.85*(1-spin)*dt
  return prior+(shear/rate-prior)*(1-math.exp(-rate))
end

function M.sample(meta,x,y,z,h,depth,width,load,slip,old,drag,dt)
  if type(meta)~='table' or not (finite(meta[1]) and finite(meta[2]) and finite(meta[3]))
    or width<.05 or width>1.5 or depth<.006 or depth>4 or load<50 then return end
  local r,fx,fy=meta[1],meta[2],meta[3]
  if r<.10 or r>1.8 or math.abs(fx*fx+fy*fy-1)>.02 then return end
  -- Estimate the supporting footprint from tyre width and radius. These
  -- are tunable snow parameters, not the tyre's internal air pressure.
  local pressure=load/(width*r)
  local ratio=pressure/55000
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
  local dx,dy,gx,gy=0,0,0,0
  if old then
    dx,dy=x-old.x,y-old.y
    local d2=dx*dx+dy*dy
    if d2>.0025 and (h-old.z)^2<.49*d2 then
      gx,gy=(h-old.z)*dx/d2,(h-old.z)*dy/d2
    end
  end
  local length=sqrt(dx*dx+dy*dy)
  -- Signed excess tread speed is zero under braking. Older packets
  -- have only the absolute slip, so retain that fallback for them.
  local excess=finite(meta[4]) and math.abs(meta[4]) or slip
  local spin=z<=h+top and min(1,max(0,(excess-.7)/6)) or 0
  local dig=churn(old,dt,length,r,spin)
  local sink=min(.985,.06+.83*ratio^.65)
  -- The first tread blocks shear some powder. Subsequent revolutions
  -- remove a diminishing share of the material still above the road.
  sink=sink+spin*min(.28*sqrt(ratio),.48*(.995-sink))
  sink=sink+dig*(.995-sink)
  local cushion=.47*(.025+.045*r)
  sink=min(sink,max(0,1-(z-h+cushion)/depth))
  local bed=min(top,depth*(1-sink))
  -- Sample just beyond the nose of our own contact patch. Measuring
  -- only the centre would see the last stamp at low speed/high FPS.
  local front=level
  if length>.005 then
    local lead=(.21+.5*width*math.abs(dx*fy-dy*fx)/length)/length
    front=at(x+dx*lead,y+dy*lead)
  end
  local cut=depth*max(0,sink+front)
  -- Less work per metre when a floating tread folds only a shallow
  -- layer. A thin residual film shares its load with native ground.
  local plough=1+min(.24,max(0,cut-.08)*.65)
  local rolling=min(.52,.018*min(1,depth/.09)+plough*(.06+.26*min(1,ratio)^1.5)*cut/r)
  local capacity=min(2.15,bed*26)
  return {sink=sink,fx=fx,fy=fy,bed=h+bed,gradeX=gx,gradeY=gy,
    rolling=rolling*drag,capacity=capacity,dig=dig,throw=spin*(.55+.45*dig)}
end

return M
