-- Stateless world-space drifts and texture coordinates. All detail levels
-- share the same field, independent of order, player position and frame.
local M={}
local sin,cos=math.sin,math.cos
function M.factor(x,y)
  local gust=sin(.231*x-.167*y+1.4*sin(.119*x+.206*y))
  local drift=cos(.474*y+.361*x+.91*gust+sin(.39*x))
  return 1+.106*gust+.072*drift+.038*sin(1.37*x+1.06*y+drift)
    +.024*sin(3.2*y-1.8*x+sin(.9*x))
end

-- Smooth shear in two rotated directions makes the local angle and
-- period vary without a UV discontinuity at any block boundary.
function M.uv(x,y)
  local u=.203*x+.145*y
  local v=.145*x-.203*y
  u=u+.86*sin(.57*v+sin(.164*u))+.13*cos(1.68*v+.45*u)
  v=v+.72*sin(.68*u+cos(.272*v))+.14*cos(1.26*u-.32*v)
  return u,v
end
return M
