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
-- Every write that changes the surface sets this flag. The extension uses
-- it to refresh the fine surface in the same frame, however low the FPS is.
local touched = false
local transfer, nominal
local refs, ids, deltas = {}, {}, {}
-- A press records what it wrote, so whatever it compresses can be pushed
-- into the berms along the path instead of disappearing under the wheel.
local pressed, spot
function M.reset()
  tiles, count, clock, serial = {}, 0, 0, 0
  touched = false
  transfer,nominal,refs,ids,deltas,pressed,spot=nil,nil,{},{},{},nil,nil
end
function M.advance(dt, seconds)
  clock = clock + max(0, dt) / max(10, seconds)
end
function M.now() return clock end
-- Read and clear the change flag in one step.
function M.touched()
  local value = touched
  touched = false
  return value
end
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
function M.beginTransfer(depth)
  transfer,nominal=0,depth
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
  if pressed and change and change<0 and spot then
    local n=pressed.n+1
    pressed.n=n
    pressed.t[n],pressed.p[n],pressed.z[n],pressed.d[n]=t,p,spot.z,-change
  end
  t.amount[p], t.z[p], t.at[p] = value,z,clock
  touched = true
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
  transfer,nominal=nil,nil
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
local function sweep(ax, ay, az, bx, by, bz, width, load, slip, dirty, cutA, cutB, transport, maxSpan, thickA, thickB, gravity)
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
  local r = width * 0.5 / STEP + spin * 0.44
  local shoulder = transport and min(2,0.5+thickB*1.5) or cutA and 2.45 or 1.65 + 0.8 * spin
  local reach = r + shoulder
  local removed, slope, span = 0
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
            if pressed then spot=spot or {z=z} spot.z=z end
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
                nextHeight = min(old,max(0,old)*(1-weight) - cut*weight)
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
              -- A wheel held up by the spring may not dig deeper than the
              -- snow it actually rests in, otherwise snow vanishes under
              -- it. What it would have dug goes into the side berms below.
              local limit = min(0.96, imprint + settle)
              if gravity then limit = min(limit, max(0.05, -old * 1.7)) end
              nextHeight = min(old, -limit * profile)
            elseif inv > 0 and along >= -1e-7 and along <= len2 + 1e-7 and old >= 0 then
              -- Place displaced powder along the sides, not in a sequence
              -- of rings ahead of / behind each tyre.
              local a = (d - 0.4) / (shoulder - 0.4)
              nextHeight = max(old, (0.19 + spin * 0.19) * imprint * 4 * a * (1 - a))
            elseif old >= 0 and inv == 0 then
              local a = (d - 0.4) / (shoulder - 0.4)
              nextHeight = max(old, (0.08 + spin * 0.16) * imprint * 4 * a * (1 - a))
            end
            if nextHeight and (abs(nextHeight - old) > 0.0001 or (not cutA and d < 0 and old < 0)) then
              -- The neighbouring tile also stores edge samples. Count them once.
              if transport and i < ox+N and j < oy+N then
                removed = removed + (old-nextHeight)*(thickA+(thickB-thickA)*s)
              end
              write(t,p,z,nextHeight,nextHeight-old)
              dirty[k] = true
            end
          end
        end
      end
    end
  end
  return removed * STEP * STEP
end
local bank

-- `gravity` keeps a wheel floating on a spring from imprinting deeper
-- than the snow it rests in, so a press never loses more snow than the
-- actual load can pack. The rest ends up in the berms along the path.
function M.press(ax,ay,az,bx,by,bz,width,load,slip,dirty,maxSpan,gravity,dirx,diry)
  pressed={n=0,t={},p={},z={},d={}}
  spot={z=0}
  -- Remember every sample the sweep compresses so its volume can be
  -- handed to the berms afterwards. The sweep itself knows which samples
  -- it really wrote.
  gravity = gravity and true or nil
  local ok,removed=pcall(sweep,ax,ay,az,bx,by,bz,width,load,slip,dirty,nil,nil,nil,maxSpan,nil,nil,gravity)
  local list=pressed
  pressed,spot=nil,nil
  if not ok then error(removed,0) end
  if not gravity or list.n==0 then return removed end
  -- Push the packed snow to both sides of the tyre, weighted by how much
  -- each sample actually lost, so nothing disappears under the wheel.
  local volume, lx, ly, ox, oy = 0, 0, 0, 0, 0
  for i=1,list.n do volume=volume+list.d[i]*STEP*STEP end
  local dx,dy=bx-ax,by-ay
  local len=sqrt(dx*dx+dy*dy)
  if len<.2 then
    if dirx and diry and (dirx*dirx+diry*diry)>.01 then
      len=sqrt(dirx*dirx+diry*diry)
      dx,dy=dirx,diry
    else
      dx,dy,len=0,1,1
    end
  end
  local cx,cy=(ax+bx)*.5,(ay+by)*.5
  ox,oy=-dy/len,dx/len
  local r=min(1.6,max(.34,width*.5+.3))
  -- Both berms together must be able to take everything the press
  -- compressed, otherwise snow still disappears under the wheel.
  -- A tyre throws snow up a wall a few hands high, so the berm always has
  -- a real shoulder to pile on. Too low a cap made presses look as if the
  -- snow had vanished, even though every cubic centimetre was accounted for.
  local cap=min(.34,max(.12,volume/max(.4,2*max(.4,len)*r*1.4)))
  local placed=0
  for side=-1,1,2 do
    -- The shoulder starts at the edge of the tyre, not outside it: snow
    -- thrown up by the tread piles against the side of the rut.
    local off=max(.2,r*.55)
    local ox1,oy1=cx+ox*side*off,cy+oy*side*off
    local ox2,oy2=bx+ox*side*off,by+oy*side*off
    if (ox2-ox1)^2+(oy2-oy1)^2<.01 then ox2,oy2=ox1+dx*.5,oy1+dy*.5 end
    placed=placed+bank(ox1,oy1,az,ox2,oy2,bz,r,volume,cap,dirty,1,1)
  end
  return removed, placed
end
function M.push(ax,ay,az,bx,by,bz,cutA,cutB,dirty,transport,maxSpan,thickA,thickB)
  return sweep(ax,ay,az,bx,by,bz,0.38,0,0,dirty,cutA,cutB,transport,maxSpan,thickA,thickB)
end

-- Return the actual volume received by the lattice, in cubic metres.
-- Limits are in metres above fresh snow. Taper the ceiling as well as
-- the gain to keep saturated banks round instead of flat-topped bars.
local targets, indices, gains, levels, floors = {}, {}, {}, {}, {}
function bank(ax,ay,az,bx,by,bz,radius,volume,cap,dirty,thickA,thickB,taper)
  local dx, dy, dz = bx-ax, by-ay, bz-az
  local len = sqrt(dx*dx+dy*dy)
  if len < .01 or len > 16 or abs(dz)>1.8 or volume < .00001 then return 0 end
  thickA, thickB = thickA or 1, thickB or thickA or 1
  local placed, n = 0, 0
  local gain = volume / (len * radius * (16/15))
  local ux, uy = dx / len, dy / len
  local reach = radius + STEP
  local x0, x1 = ceil((min(ax,bx)-reach)/STEP), floor((max(ax,bx)+reach)/STEP)
  local y0, y1 = ceil((min(ay,by)-reach)/STEP), floor((max(ay,by)+reach)/STEP)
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
            -- Fractional coverage avoids double deposition at packet joins
            -- and supports movement much shorter than a lattice cell.
            local s = x*ux+y*uy
            local overlap = min(len,s+STEP*.5)-max(0,s-STEP*.5)
            -- A rolling front needs rounded tips. Adjacent segments of a
            -- V blade share the same height limit at their intersection.
            if taper=='round' then overlap=STEP*smooth(1+min(s,len-s)/(.5*radius)) end
            if overlap>0 then
              local f=clamp(s/len)
              local z, p = az+dz*f, (j-oy)*SIDE+i-ox+1
              t = t or obtain(k,dirty)
              local old = read(t,p,z)
              local thick = thickA+(thickB-thickA)*f
              local profile=(1-side*side)^2
              if taper and taper~='round' then profile = profile*smooth(min(s,len-s)/max(STEP,min(.4*len,taper))) end
              -- The blade can run in a 4 cm rut next to a 1.4 m bank.
              -- Limit the *fraction* as well as the estimated height so
              -- a thin source never raises a spike on its thicker neighbour.
              local ceiling=cap*profile
              if nominal and thick<nominal then ceiling=ceiling*thick/nominal end
              if thick>.003 and old>=0 and old*thick<ceiling then
                local add = min(ceiling - old*thick, gain*profile*overlap/STEP)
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
  -- Two deposits can share one sample: the common edge of two tiles and
  -- two overlapping banks. Merge them before the split, or the later
  -- write overwrites the earlier one and that snow is gone.
  local mark, merged = {}, {}
  for i=1,n do
    local t,p = targets[i],indices[i]
    local key = tostring(t)..':'..p
    local first = mark[key]
    if first then
      merged[first] = merged[first] + gains[i]
    else
      mark[key] = i
      merged[i] = gains[i]
    end
  end
  local capacity = 0
  for i=1,n do capacity = capacity + (merged[i] or 0) end
  local scale = capacity>0 and min(1,volume/(capacity*STEP*STEP)) or 0
  -- Two deposits can share one sample: the common edge of two tiles and
  -- two overlapping banks. Merge them, or the later write overwrites the
  -- earlier one and its snow is gone.
  local done = 0
  for i=1,n do
    local t,p = targets[i],indices[i]
    local gain = merged[i]
    if gain then
      local change=gain*scale
      -- Two banks can reach the same sample. Add to whatever is already
      -- there instead of overwriting it, so no snow disappears.
      local before = read(t,p,floors[i])
      local height = before+change
      -- A saturated pile spreads sideways instead of growing into a spike.
      if taper and height > cap then
        local spare = height-cap
        if spare > cap*.02 then
          spill=spill or {n=0,t={},p={},z={},d={}}
          spill.n=(spill.n or 0)+1
          spill.t[spill.n],spill.p[spill.n],spill.z[spill.n],spill.d[spill.n]=t,p,floors[i],spare
        end
        height = cap
      end
      write(t,p,floors[i],height,height-before)
      -- Count what actually landed, not the sample's own estimate, or
      -- the shared samples at a tile seam are counted twice.
      done = done + (height-before)
    end
    targets[i] = nil
  end
  local total = min(placed, done)*STEP*STEP*scale
  -- What a saturated pile could not hold, plus whatever this sweep could
  -- not place at all, is spread along its base instead of vanishing.
  local extra = capacity*STEP*STEP*scale - done*STEP*STEP*scale
  if extra > .00001 then
    spill=spill or {n=0,t={},p={},z={},d={}}
    local idx=(spill.n or 0)+1
    spill.n=idx
    spill.t[idx],spill.p[idx],spill.z[idx],spill.d[idx]=nil,0,0,extra
  end
  if spill and spill.n>0 then
    local excess=0
    for i=1,spill.n do
      local share=spill.d[i] or 0
      -- Snow a pile could not hold is spread at once. Snow the sweep could
      -- not place at all is spread three times over: it is a shortfall of
      -- the estimate above, not a physical surplus, and the berms must
      -- still end up holding what the tyre pressed down.
      if not spill.t[i] then share=share*3 end
      excess=excess+share
      spill.d[i]=nil
    end
    for i=1,spill.n do spill.t[i],spill.p[i],spill.z[i]=nil,nil,nil end
    local reach=(len+2*radius)*2*radius
    local spread=min(.3,max(.05,excess*STEP*STEP/(max(.2,reach)*1.6)))
    local moved=bank(ax,ay,az,bx,by,bz,radius+STEP*1.5,excess*STEP*STEP,spread,dirty,thickA,thickB)
    total=total+moved
    spill=nil
  end
  return total
end
M.bank=bank
return M
