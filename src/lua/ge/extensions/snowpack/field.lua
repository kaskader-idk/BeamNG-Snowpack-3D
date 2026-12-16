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
function M.reset()
  tiles, count, clock, serial = {}, 0, 0, 0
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
            other.amount[j*SIDE+i+1] = nil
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

-- Resistance samples the *previous* shape, so the axle behind a front tyre
-- sees its rut, and a wheel driving onto a bank meets fresh resistance.
function M.displacement(x, y, z)
  local gx, gy = floor(x / STEP + 0.5), floor(y / STEP + 0.5)
  local tx, ty = floor(gx / N), floor(gy / N)
  local t = M.lookup(key(tx, ty))
  if not t then return 0 end
  return read(t, 1 + (gy - ty * N) * SIDE + gx - tx * N, z)
end
function M.looseness(x,y,z)
  return clamp(1 + M.displacement(x,y,z))
end

-- Sweep a tyre or body footprint along a measured segment in lattice units.
-- Neighbouring tiles both store their common edge, including negative coords.
local function sweep(ax, ay, az, bx, by, bz, width, load, slip, dirty, cutA, cutB, transport, maxSpan)
  ax, ay, bx, by = ax / STEP, ay / STEP, bx / STEP, by / STEP
  local dx, dy, dz = bx - ax, by - ay, bz - az
  local len2 = dx * dx + dy * dy
  if len2 > (min(10,maxSpan or 5) / STEP)^2 or abs(dz) > 1.8 then
    ax, ay, az, dx, dy, dz, len2 = bx, by, bz, 0, 0, 0, 0
    cutA = cutB
  end
  local inv = len2 > 0.001 and 1 / len2 or 0
  if cutB and inv == 0 then cutA, az = cutB, bz end
  width = min(0.7, max(0.11, width))
  local spin = clamp((abs(slip) - 0.6) / 5)
  local pressure = clamp(load / (width * 24000))
  local imprint = 0.43 + 0.41 * sqrt(pressure) + 0.14 * spin
  local r = width * 0.5 / STEP + spin * 0.44
  local shoulder = transport and 0.4 or cutA and 2.45 or 1.65 + 0.8 * spin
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
            t = t or obtain(k, dirty)
            local old = read(t, p, z)
            local nextHeight
            if cutA then
              -- The underside clips only snow protruding above the measured
              -- clearance. Overlapping parts never multiply compaction.
              local cut = cutA + (cutB - cutA) * s
              if d < 0.4 and old > -cut then
                nextHeight = old - (old + cut) * smooth((0.4 - d) / 1.16)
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
              if transport and i < ox+N and j < oy+N then removed = removed + old-nextHeight end
              t.amount[p], t.z[p], t.at[p] = nextHeight, z, clock
              dirty[k] = true
            end
          end
        end
      end
    end
  end
  return removed * STEP * STEP
end
function M.press(ax,ay,az,bx,by,bz,width,load,slip,dirty,maxSpan)
  sweep(ax,ay,az,bx,by,bz,width,load,slip,dirty,nil,nil,nil,maxSpan)
end
function M.push(ax,ay,az,bx,by,bz,cutA,cutB,dirty,transport,maxSpan)
  return sweep(ax,ay,az,bx,by,bz,0.38,0,0,dirty,cutA,cutB,transport,maxSpan)
end

-- Spread removed snow along an outer edge. Volume is in m² times the
-- nominal layer depth. A compact quartic profile integrates to 16r/15.
function M.bank(ax,ay,az,bx,by,bz,radius,volume,cap,dirty)
  local dx, dy, dz = bx-ax, by-ay, bz-az
  local len = sqrt(dx*dx+dy*dy)
  if len < .01 or len > 12 or abs(dz)>1.8 or volume < .0001 then return end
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
        for i = max(x0,ox), min(x1,ox+N) do
          local x = i*STEP-ax
          local side = (x*uy-y*ux)/radius
          if abs(side)<1 then
            -- Fractional coverage avoids double deposition at packet joins
            -- and supports movement much shorter than a lattice cell.
            local s = x*ux+y*uy
            local overlap = min(len,s+STEP*.5)-max(0,s-STEP*.5)
            if overlap>0 then
              local z, p = az+dz*clamp(s/len), (j-oy)*SIDE+i-ox+1
              t = t or obtain(k,dirty)
              local old = read(t,p,z)
              if old>=0 and old<cap then
                local nextHeight = min(cap,old + gain*(1-side*side)^2*overlap/STEP)
                if nextHeight-old > .0001 then
                  t.amount[p], t.z[p], t.at[p] = nextHeight,z,clock
                  dirty[k] = true
                end
              end
            end
          end
        end
      end
    end
  end
end
return M
