-- Sparse, world-anchored snow displacement. A negative fraction is compression,
-- a positive one is a berm. Only touched tiles survive outside the view.
local M = {}
local abs, floor, ceil, min, max, sqrt = math.abs, math.floor, math.ceil, math.min, math.max, math.sqrt
local N, STEP = 40, 0.08
local SIZE, SIDE = N * STEP, N + 1
local CACHE_LIMIT = 384
local function key(x, y) return x * 16777216 + y end
M.size, M.n, M.step, M.key = SIZE, N, STEP, key
local function clamp(t) return min(1, max(0, t)) end
local function smooth(t)
  t = clamp(t)
  return t * t * (3 - t - t)
end
M.smooth = smooth

local tiles, count, clock, serial = {}, 0, 0, 0
local transfer, nominal, blade
local refs, ids, deltas = {}, {}, {}
function M.reset()
  tiles, count, clock, serial = {}, 0, 0, 0
  transfer,nominal,blade,refs,ids,deltas=nil,nil,nil,{},{},{}
end
function M.advance(dt, seconds)
  clock = clock + max(0, dt) / max(10, seconds)
end
function M.now() return clock end
function M.count() return count end

-- Also remove the border copies or returning to a half-evicted track would
-- leave a vertical split where the two meshes share their last row.
local function evict(victim, dirty)
  tiles[victim], dirty[victim] = nil, true
  for y = -1, 1 do
    for x = -1, 1 do
      local k = victim + key(x,y)
      local other = tiles[k]
      if other then
        for j = y<0 and N or 0, y>0 and 0 or N do
          for i = x<0 and N or 0, x>0 and 0 or N do
            local p=j*SIDE+i+1
            other.amount[p] = nil
            if other.packed then other.packed[p] = nil end
          end
        end
        dirty[k] = true
      end
    end
  end
end
local function obtain(k, dirty)
  local t = tiles[k]
  if not t then
    if count >= CACHE_LIMIT then
      local oldest, victim = math.huge
      for id, data in pairs(tiles) do
        if data.used < oldest then oldest, victim = data.used, id end
      end
      evict(victim, dirty)
      count = count - 1
    end
    t = {amount = {}, at = {}, z = {}}
    tiles[k], count = t, count + 1
  end
  serial = serial + 1
  t.used, t.last = serial, clock
  return t
end

function M.lookup(k)
  local t = tiles[k]
  if t and clock - t.last < 1 then return t end
end

local function read(t, i, z)
  local v = t.amount[i]
  if not v or abs(t.z[i] - z) > 0.58 then return 0 end
  return v * max(0, 1 - (clock - t.at[i]))
end
M.read = read

-- Heights alone cannot describe compaction. Track the extra loose-snow
-- equivalent per cell, under the same cache and expiry policy as the rut.
-- Reuse one transaction buffer for a complete blade or chassis sweep.
function M.beginTransfer(depth,plough)
  transfer,nominal,blade=0,depth,plough
end
local function write(t,p,z,value,change)
  local packed=t.packed
  if packed and packed[p] then
    packed[p]=abs(t.z[p]-z)<=.58 and packed[p]*max(0,1-(clock-t.at[p])) or nil
  end
  if transfer and change then
    transfer=transfer+1
    refs[transfer],ids[transfer],deltas[transfer]=t,p,change
  end
  t.amount[p], t.z[p], t.at[p] = value,z,clock
end
function M.settle(removed,placed)
  -- The banks carry up to 2.6 times their own volume in powder. The
  -- remainder packs into the floor of the rut, proportional to each cut.
  local extra=max(0,removed-placed)
  local banks=min(extra,1.6*placed)
  local above=placed>0 and banks/placed or 0
  local below=removed>0 and (extra-banks)/removed or 0
  for i=1,transfer do
    local t,p,q=refs[i],ids[i],deltas[i]
    local delta=q>0 and q*above or -q*below
    if delta>0 then
      if not t.packed then t.packed={} end
      t.packed[p]=(t.packed[p] or 0)+delta
    end
    refs[i]=nil
  end
  transfer,nominal,blade=nil,nil,nil
end

-- Resistance samples the *previous* shape, so the axle behind a front tyre
-- sees its rut, and a wheel driving onto a bank meets fresh resistance.
local function location(x,y)
  local gx, gy = floor(x / STEP + 0.5), floor(y / STEP + 0.5)
  local tx, ty = floor(gx / N), floor(gy / N)
  return M.lookup(key(tx,ty)), 1 + (gy - ty * N) * SIDE + gx - tx * N
end
function M.displacement(x, y, z)
  local t,i = location(x,y)
  if not t then return 0 end
  return read(t,i,z)
end
function M.looseness(x,y,z)
  local t,i = location(x,y)
  if not t then return 1 end
  local value=read(t,i,z)
  local packed=t.packed and t.packed[i]
  if not packed or value==0 then return clamp(1+value) end
  return clamp(1+value)/(1+.35*packed*max(0,1-(clock-t.at[i])))
end

-- Sweep a tyre or body footprint along a measured segment in lattice units.
-- Neighbouring tiles both store their common edge, including negative coords.
local function sweep(ax, ay, az, bx, by, bz, width, load, slip, dirty, cutA, cutB, transport, maxSpan, thickA, thickB, light, size, lateral)
  thickA, thickB = thickA or 1, thickB or thickA or 1
  ax, ay, bx, by = ax / STEP, ay / STEP, bx / STEP, by / STEP
  local dx, dy, dz = bx - ax, by - ay, bz - az
  local len2 = dx * dx + dy * dy
  if len2 > (min(10,maxSpan or 5) / STEP)^2 or abs(dz) > 1.8 then
    ax, ay, az, dx, dy, dz, len2 = bx, by, bz, 0, 0, 0, 0
    cutA, thickA = cutB, thickB
  end
  local inv = len2 > 0.001 and 1 / len2 or 0
  if cutB and inv == 0 then cutA, az, thickA = cutB, bz, thickB end
  width = min(0.7, max(0.11, width))
  local spin = clamp((abs(slip) - 0.6) / 5)
  local pressure = clamp(load / (width * 24000))
  local imprint = 0.43 + 0.41 * sqrt(pressure) + 0.14 * spin
  if light then imprint = .05 + .22 * sqrt(pressure) end
  local r = width * 0.5 / STEP + spin * 0.44
  local shoulder = transport and (.6+(blade and 7 or 3.4)*min(1.2,max(thickA,thickB))) or cutA and 2.45 or 1.65 + 0.8 * spin
  local crown = transport and min(1.35,(blade and .38 or .31)/max(.01,nominal or thickB))
  local lift = not cutA and width*imprint/(2*shoulder*STEP*1.4)
  local reach = r + shoulder
  -- A vehicle pushes a wave ahead of its whole front, not just ahead of one
  -- tyre, and throws most of it out to the sides. `size` is the half width
  -- of the body in metres, `lateral` how much of the displaced snow goes
  -- sideways instead of straight ahead.
  local lead = not cutA and inv > 0 and width < .45
  local crownCap = 0
  if lead then
    local body = max(0, size or 1.1)
    local ahead = min(1.8, max(.6, body * .45))
    shoulder = shoulder + (ahead / STEP - shoulder) * .8
    -- The crest is as high as the snow is deep in front of the car: that is
    -- what a real bumper ploughs up. Never more than a hand and a half.
    local snow = clamp(thickA or 1, 0, 1.6)
    crownCap = min(.42, .16 + .20 * snow) * (1 - .45 * (lateral or .7))
    lift = width * imprint / (2 * shoulder * STEP * 1.4) * (1 - (lateral or .7))
  end
  local removed, placed, slope, span = 0, 0
  -- Restrict long diagonal sweeps to the strip around the contact path.
  if abs(dy) > reach then
    slope, span = dx/dy, reach * sqrt(len2) / abs(dy)
  end
  local x0, x1 = ceil(min(ax, bx) - reach), floor(max(ax, bx) + reach)
  local y0, y1 = ceil(min(ay, by) - reach), floor(max(ay, by) + reach)
  for ty = ceil(y0 / N) - 1, floor(y1 / N) do
    for tx = ceil(x0 / N) - 1, floor(x1 / N) do
      local k, t = key(tx, ty), nil
      local ox, oy = tx * N, ty * N
      for j = max(y0, oy), min(y1, oy + N) do
        local left, right = max(x0,ox), min(x1,ox+N)
        if slope then
          local centre = ax + (j-ay)*slope
          left, right = max(left,ceil(centre-span)), min(right,floor(centre+span))
        end
        for i = left, right do
          local x, y = i - ax, j - ay
          local along = x * dx + y * dy
          local s = clamp(along * inv)
          x, y = x - dx * s, y - dy * s
          local dist2 = x * x + y * y
          if dist2 < reach * reach then
            local d = sqrt(dist2) - r
            local p, z = (j - oy) * SIDE + i - ox + 1, az + dz * s
            t = t or obtain(k, dirty)
            local old = read(t, p, z)
            local nextHeight
            if cutA then
              -- The underside clips only snow protruding above the measured
              -- clearance. Overlapping parts never multiply compaction.
              local cut = cutA + (cutB - cutA) * s
              if d < (transport and shoulder or 0.4) and old > -cut then
                -- A wide, soft shoulder in deep powder. A second sample on
                -- the very same path cannot dig the bevel deeper each tick.
                local edge = transport and shoulder or .4
                local weight = smooth((edge - d) / (edge + .76))
                -- Clip to a fixed envelope. Multiplying an existing ridge
                -- by this weight on every overlapping pass makes it collapse
                -- into a sharp edge at the end of the blade's footprint.
                nextHeight = min(old,(crown or max(0,old))*(1-weight) - cut*weight)
              elseif not transport and d >= 0.4 and cut > 0 and old >= 0 and inv > 0
                  and along >= -1e-7 and along <= len2 + 1e-7 then
                local a = (d - 0.4) / (shoulder - 0.4)
                nextHeight = max(old, 0.36 * cut * 4 * a * (1 - a))
              end
            elseif d < 0.4 then
              local profile = smooth((0.4 - d) / 1.16)
              -- The first pass compacts loose grains. Later passes settle
              -- packed snow a little further, but cannot cut below the road.
              local settle = max(0, -old) * 0.19
              nextHeight = min(old, -min(0.96, imprint + settle) * profile)
            elseif old >= 0 and (inv == 0 or along >= -1e-7) then
              -- The leading half of the tyre pushes up a rounded wave.
              -- The next pass picks its centre back up, leaving the two
              -- shoulders in place. Never add a ring at the trailing end.
              local a = (d - 0.4) / (shoulder - 0.4)
              local profile = 4*a*(1-a)
              local height = inv==0 and (.08+spin*.16) or (.34+spin*.15)
              if inv>0 and along>len2 then height = height + .27*(along-len2)*sqrt(inv/dist2) end
              -- Broaden the crest against the tread edge. Estimate its
              -- ceiling in metres from the cut per metre of travel and
              -- both shoulders. The exact budget is applied after sampling.
              local thick=thickA+(thickB-thickA)*s
              local cap=min(crownCap>0 and crownCap or .34,max(.12,lift*thick))
              local peak=min(height*imprint,cap/max(.001,thick))
              nextHeight=max(old,peak*profile*(2-profile))
            end
            if nextHeight and (abs(nextHeight - old) > 0.0001 or (not cutA and d < 0 and old < 0)) then
              -- The neighbouring tile also stores edge samples. Count them once.
              local change = nextHeight-old
              if (transport or not cutA) and i < ox+N and j < oy+N then
                local amount = change*(thickA+(thickB-thickA)*s)
                if amount<0 then removed=removed-amount else placed=placed+amount end
              end
              write(t,p,z,nextHeight,change)
              dirty[k] = true
            end
          end
        end
      end
    end
  end
  return removed * STEP * STEP, placed * STEP * STEP
end
function M.press(ax,ay,az,bx,by,bz,width,load,slip,dirty,maxSpan,light,thickA,thickB,size,lateral)
  M.beginTransfer(thickA)
  local removed,placed=sweep(ax,ay,az,bx,by,bz,width,load,slip,dirty,nil,nil,nil,maxSpan,thickA,thickB,light,size,lateral)
  -- A turn on a pre-cut track can expose fresh shoulders with little
  -- powder left to move. Limit every deposit, including tile-edge copies,
  -- to the material actually lifted by this pass.
  if placed>removed then
    local scale=removed/placed
    for i=1,transfer do
      local q=deltas[i]
      if q>0 then
        local t,p=refs[i],ids[i]
        t.amount[p]=t.amount[p]-q*(1-scale)
        deltas[i]=q*scale
      end
    end
    placed=removed
  end
  M.settle(removed,placed)
  return removed,placed
end
function M.push(ax,ay,az,bx,by,bz,cutA,cutB,dirty,transport,maxSpan,thickA,thickB)
  local removed=sweep(ax,ay,az,bx,by,bz,0.38,0,0,dirty,cutA,cutB,transport,maxSpan,thickA,thickB)
  return removed
end

-- Return the actual volume received by the lattice, in cubic metres.
-- Limits are in metres above fresh snow. Taper the ceiling as well as
-- the gain to keep saturated banks round instead of flat-topped bars.
local targets, indices, gains, levels, floors = {}, {}, {}, {}, {}
function M.bank(ax,ay,az,bx,by,bz,radius,volume,cap,dirty,thickA,thickB,taper)
  local dx, dy, dz = bx-ax, by-ay, bz-az
  local len = sqrt(dx*dx+dy*dy)
  if len < .01 or len > 16 or abs(dz)>1.8 or volume < .00001 then return 0 end
  thickA, thickB = thickA or 1, thickB or thickA or 1
  local placed, n = 0, 0
  local gain = min(cap,volume / (len * radius * (16/15)))
  local ux, uy = dx / len, dy / len
  local feather = min(.45,radius*.65)
  -- Project the footprint onto each axis. A slow blade often advances
  -- only a few centimetres between packets, much less than its width.
  local reachX = radius*abs(uy) + feather*abs(ux)
  local reachY = radius*abs(ux) + feather*abs(uy)
  local x0, x1 = ceil((min(ax,bx)-reachX)/STEP), floor((max(ax,bx)+reachX)/STEP)
  local y0, y1 = ceil((min(ay,by)-reachY)/STEP), floor((max(ay,by)+reachY)/STEP)
  for ty = ceil(y0/N)-1, floor(y1/N) do
    for tx = ceil(x0/N)-1, floor(x1/N) do
      local k, t = key(tx,ty), nil
      local ox, oy = tx*N, ty*N
      for j = max(y0,oy), min(y1,oy+N) do
        local y = j*STEP-ay
        local left, right = max(x0,ox), min(x1,ox+N)
        if abs(uy)>.25 then
          local centre = ax+y*ux/uy
          local extent = radius/abs(uy)
          left = max(left,ceil((centre-extent)/STEP))
          right = min(right,floor((centre+extent)/STEP))
        end
        for i = left,right do
          local x = i*STEP-ax
          local side = (x*uy-y*ux)/radius
          if abs(side)<1 then
            -- Integrate the same smooth kernel over the length of every
            -- segment. Its cumulative weights telescope at packet joins
            -- and round both ends, even when a step is shorter than a cell.
            local s = x*ux+y*uy
            local overlap
            if not taper then
              overlap=smooth(.5+s/(2*feather))-smooth(.5+(s-len)/(2*feather))
            elseif taper=='round' then
              overlap=smooth(1+min(s,len-s)/feather)
            else
              overlap=smooth(min(s,len-s)/max(STEP,min(.4*len,taper)))
            end
            if overlap>0 then
              local f=clamp(s/len)
              local z, p = az+dz*f, (j-oy)*SIDE+i-ox+1
              t = t or obtain(k,dirty)
              local old = read(t,p,z)
              local thick = thickA+(thickB-thickA)*f
              local profile=(1-side*side)^2
              -- The blade can run in a 4 cm rut next to a 1.4 m bank.
              -- Limit the *fraction* as well as the estimated height so
              -- a thin source never raises a spike on its thicker neighbour.
              local ceiling=cap*profile
              if nominal and thick<nominal then ceiling=ceiling*thick/nominal end
              if taper then ceiling=ceiling*overlap end
              if thick>.003 and old*thick<ceiling then
                -- Crossed ruts may also receive displaced snow. Skipping
                -- negative cells would end the bank abruptly at each rut.
                local add = min(ceiling - old*thick, gain*profile*overlap)
                if add>0 then
                  if i < ox+N and j < oy+N then placed = placed + add end
                  n=n+1
                  targets[n],indices[n],gains[n],levels[n],floors[n]=t,p,add/thick,old,z
                  dirty[k] = true
                end
              end
            end
          end
        end
      end
    end
  end
  -- Normalize after sampling so even sub-cell sweeps use the exact same
  -- budget on both sides of a tile boundary, including four-way corners.
  local scale = placed>0 and min(1,volume/(placed*STEP*STEP)) or 0
  for i=1,n do
    local t,p = targets[i],indices[i]
    local change=gains[i]*scale
    write(t,p,floors[i],levels[i]+change,change)
    targets[i] = nil
  end
  return placed*STEP*STEP*scale
end
return M
