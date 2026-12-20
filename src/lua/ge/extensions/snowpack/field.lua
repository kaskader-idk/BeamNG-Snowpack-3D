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
local transfer, nominal, blade, wake
function M.onChange(fn) wake=fn end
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
            if other.bed then other.bed[p] = nil end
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
    local tx=floor(k/16777216+.5)
    t = {amount = {}, at = {}, z = {}, gx=tx*N, gy=(k-key(tx,0))*N}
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
  if t.bed and t.bed[p] then
    t.bed[p]=abs(t.z[p]-z)<=.58 and t.bed[p]*max(0,1-(clock-t.at[p])) or nil
  end
  local packed=t.packed
  if packed and packed[p] then
    packed[p]=abs(t.z[p]-z)<=.58 and packed[p]*max(0,1-(clock-t.at[p])) or nil
  end
  if transfer and change then
    transfer=transfer+1
    refs[transfer],ids[transfer],deltas[transfer]=t,p,change
  end
  t.amount[p], t.z[p], t.at[p] = value,z,clock
  if wake and change and abs(change)>.001 then
    local x,y=(p-1)%SIDE,floor((p-1)/SIDE)
    if x<N and y<N then wake(t.gx+x,t.gy+y) end
  end
end
function M.settle(removed,placed,collect)
  -- The banks carry up to 2.6 times their own volume in powder. The
  -- remainder packs into the floor of the rut, proportional to each cut.
  local extra=max(0,removed-placed)
  local captured=collect and min(extra,max(0,collect(extra) or 0)) or 0
  extra=extra-captured
  local banks=min(extra,1.6*placed)
  local above=placed>0 and banks/placed or 0
  local below=removed>0 and (extra-banks)/removed or 0
  for i=1,transfer do
    local t,p,q=refs[i],ids[i],deltas[i]
    -- Retain the compressed floor beneath any later avalanche. New
    -- grains that land in a rut are mobile even below the virgin level.
    if q<0 and t.amount[p]<0 then
      if not t.bed then t.bed={} end
      t.bed[p]=min(t.bed[p] or 0,t.amount[p])
    end
    local delta=q>0 and q*above or -q*below
    if delta>0 then
      if not t.packed then t.packed={} end
      t.packed[p]=(t.packed[p] or 0)+delta
    end
    refs[i]=nil
  end
  transfer,nominal,blade=nil,nil,nil
  return captured
end

-- Loose snow slides over an anchored compacted layer. All copies of
-- a shared edge must move together, even across negative tile corners.
function M.column(i,j,z)
  local tx,ty=floor(i/N),floor(j/N)
  local t=tiles[key(tx,ty)]
  if not t then return 0,0 end
  local p=1+(j-ty*N)*SIDE+i-tx*N
  if not t.amount[p] or abs(t.z[p]-z)>.58 then return 0,0 end
  local age=max(0,1-clock+t.at[p])
  return t.amount[p]*age,(t.packed and t.packed[p] or 0)*age,(t.bed and t.bed[p] or 0)*age
end
function M.setColumn(i,j,z,value,dirty)
  for y=ceil(j/N)-1,floor(j/N) do
    for x=ceil(i/N)-1,floor(i/N) do
      local k=key(x,y)
      write(obtain(k,dirty),1+(j-y*N)*SIDE+i-x*N,z,value)
      dirty[k]=true
    end
  end
end

-- Reconstruct the visible surface from a compact radial footprint. A
-- point sample at every other vertex aliases a 20 cm tread into teeth.
-- Use identical world neighbours for both LODs and both sides of a seam.
function M.filtered(t,p,z,depth)
  local v=read(t,p,z)
  -- Keep the tread legible in a thin cover even at the 16 cm LOD.
  local blend=min(1,1.8*depth)
  local x,y=(p-1)%SIDE,floor((p-1)/SIDE)
  if x==0 or x==N or y==0 or y==N then
    if v==0 then return 0 end
    x,y=x+t.gx,y+t.gy
    local sum=0
    for j=-1,1 do
      for i=-1,1 do
        if i~=0 or j~=0 then
          sum=sum+M.column(x+i,y+j,z)*((i==0 or j==0) and 2 or 1)
        end
      end
    end
    return v+blend*(sum-12*v)/20
  end
  local l,r=p-SIDE,p+SIDE
  if v==0 and not (t.amount[p-1] or t.amount[p+1] or t.amount[l] or t.amount[r]) then return 0 end
  local cross=read(t,p-1,z)+read(t,p+1,z)+read(t,l,z)+read(t,r,z)
  local diagonal=read(t,l-1,z)+read(t,l+1,z)+read(t,r-1,z)+read(t,r+1,z)
  return v+blend*(2*cross+diagonal-12*v)/20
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

-- Reuse the bank buffer. Commit positive changes only once the swept
-- volume is known, so a parked wheel cannot wake or refresh a whole rim
-- of neighbouring cells when there is no more powder to move.
local targets, indices, gains, levels, floors = {}, {}, {}, {}, {}
local function deposit(n,scale)
  for i=1,n do
    local t,p = targets[i],indices[i]
    if scale>0 then
      local change=gains[i]*scale
      write(t,p,floors[i],levels[i]+change,change)
    end
    targets[i] = nil
  end
end

-- Sweep a tyre or body footprint along a measured segment in lattice units.
-- Neighbouring tiles both store their common edge, including negative coords.
local function sweep(ax, ay, az, bx, by, bz, width, load, slip, dirty, cutA, cutB, transport, maxSpan, thickA, thickB, light, sink, sinkA, fx, fy, churn)
  thickA, thickB = thickA or 1, thickB or thickA or 1
  ax, ay, bx, by = ax / STEP, ay / STEP, bx / STEP, by / STEP
  local dx, dy, dz = bx - ax, by - ay, bz - az
  local len2 = dx * dx + dy * dy
  if len2 > (min(10,maxSpan or 5) / STEP)^2 or abs(dz) > 1.8 then
    ax, ay, az, dx, dy, dz, len2 = bx, by, bz, 0, 0, 0, 0
    cutA, thickA = cutB, thickB
  end
  local inv = len2 > 0.001 and 1 / len2 or 0
  if inv == 0 and (cutB or sink) then cutA, az, thickA = cutB, bz, thickB end
  width = min(sink and 1.5 or 0.7, max(0.11, width))
  local spin = clamp((abs(slip) - 0.6) / 5)
  local pressure = clamp(load / (width * 24000))
  local imprint = 0.43 + 0.41 * sqrt(pressure) + 0.14 * spin
  if light then imprint = .05 + .22 * sqrt(pressure) end
  -- The tread tears into the edges of its own rut as it spins. Once
  -- the widened footprint is empty, the very same pass lifts nothing.
  local r = width * 0.5 / STEP + spin * 0.44 + (churn or 0)*.95
  local shoulder = transport and (.6+(blade and 7 or 3.4)*min(1.2,max(thickA,thickB))) or cutA and 2.45 or 1.65 + 0.8 * spin
  -- Sill samples are at most 23 cm apart. The swept contact needs a
  -- 12 cm radius to bridge them, with a much shorter bevel than a blade.
  local sill=transport and not blade
  if sill then
    r=.12/STEP
    shoulder=.52+min(.92,1.55*max(thickA,thickB))
  end
  local half, ux, uy, axleTravel, inverseTravel, sideRise
  if sink then
    sink=clamp(sink)
    sinkA=inv>0 and clamp(sinkA or sink) or sink
    -- A 1.5 m tyre is wide across its axle, not 1.5 m long. Sweep a
    -- short rounded contact patch even when backing up or drifting.
    -- Without a wheel heading use travel direction on a moving segment.
    if r>1.5 then
      if not fx or not fy or fx*fx+fy*fy<1e-6 then fx,fy=dx,dy end
      local len=sqrt(fx*fx+fy*fy)
      if len>.001 then
        half,ux,uy=r-1.5,-fy/len,fx/len
        axleTravel=dx*ux+dy*uy
        local forward=dx*uy-dy*ux
        if abs(forward)>.0001 then inverseTravel=1/forward end
      end
    end
    -- Broaden the banks with tread width. The rounded cross section
    -- integrates to 0.8 of its span on each side. Aim for 40% of the
    -- cut at rolling speed, with more loose spray from a spinning tyre.
    shoulder=shoulder+2.5*max(0,width-.28)
    sideRise=width*((inv>0 and .4 or .18)+.12*spin)/(1.6*(shoulder-.4)*STEP)
  end
  local crown = transport and min(1.35,(blade and .38 or .31)/max(.01,nominal or thickB))
  local lift = not cutA and width*imprint/(2*shoulder*STEP*1.4)
  local reach = r + shoulder
  -- The chassis wave is handled by body.moveGroup. Match the tyre
  -- kernel to its actual sampling radius so the outer edge falls to zero.
  local removed, placed, proposals, slope, span = 0, 0, 0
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
          if half then
            -- Closest point on the swept axle segment. Project onto its
            -- span first, then onto the path of a shoulder if outside it.
            if inverseTravel then s=clamp((x*uy-y*ux)*inverseTravel) end
            local across=x*ux+y*uy-s*axleTravel
            if abs(across)>half then
              across=across>0 and half or -half
              s=clamp((along-across*axleTravel)*inv)
            end
            x,y=x-across*ux,y-across*uy
            along=along-across*axleTravel
          end
          x, y = x - dx * s, y - dy * s
          local dist2 = x * x + y * y
          local radius=half and 1.5 or r
          if dist2 < (radius+shoulder)^2 then
            local d = sqrt(dist2) - radius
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
                local weight = smooth((edge - d) / (edge + (sill and .16 or .76)))
                -- Clip to a fixed envelope. Multiplying an existing ridge
                -- by this weight on every overlapping pass makes it collapse
                -- into a sharp edge at the end of the blade's footprint.
                nextHeight = min(old,(crown or max(0,old))*(1-weight) - cut*weight)
              elseif not transport and d >= 0.4 and cut > 0 and old >= 0 and inv > 0
                  and along >= -1e-7 and along <= len2 + 1e-7 then
                local a = (d - 0.4) / (shoulder - 0.4)
                nextHeight = max(old, 0.36 * cut * 4 * a * (1 - a))
              end
            elseif sink and d < .4 then
              -- The pressure model already accounts for slip, load and
              -- compaction. Clip to its absolute target once per cell.
              local target=sinkA+(sink-sinkA)*s
              nextHeight=min(old,-target*smooth((.4-d)/1.16))
            elseif d < 0.4 then
              local profile = smooth((0.4 - d) / 1.16)
              -- The first pass compacts loose grains. Later passes settle
              -- packed snow a little further, but cannot cut below the road.
              local packed=t.packed and t.packed[p]
              local density=packed and abs(t.z[p]-z)<.58 and packed*max(0,1-clock+t.at[p]) or 0
              local settle = max(0, -old) * 0.19 / (1+1.6*density)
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
              local cap=min(.34,max(.12,lift*thick))
              if inv>0 and width<.45 then cap=min(cap,.12+.03*spin) end
              local peak=min(height*imprint,cap/max(.001,thick))
              if sink then
                local rise=sideRise*(sinkA+(sink-sinkA)*s)
                if inv>0 and along>len2 then rise=rise*(1+.55*(along-len2)*sqrt(inv/dist2)) end
                peak=min(rise,.95,(width<.45 and .12+.03*spin or .34)/max(.001,thick))
              end
              nextHeight=max(old,peak*profile*(2-profile))
            end
            if nextHeight and (abs(nextHeight - old) > 0.0001 or (not cutA and not sink and d < 0 and old < 0)) then
              -- The neighbouring tile also stores edge samples. Count them once.
              local change = nextHeight-old
              if (transport or not cutA) and i < ox+N and j < oy+N then
                local amount = change*(thickA+(thickB-thickA)*s)
                if amount<0 then removed=removed-amount else placed=placed+amount end
              end
              if not cutA and change>0 then
                proposals=proposals+1
                targets[proposals],indices[proposals],gains[proposals],levels[proposals],floors[proposals]=t,p,change,old,z
              else
                write(t,p,z,nextHeight,change)
                dirty[k] = true
              end
            end
          end
        end
      end
    end
  end
  if proposals>0 then
    -- At a crossing or the end of a short step the proposed shoulders
    -- can exceed the available material. Scale tile copies identically.
    local scale=placed>0 and min(1,removed*(sink and .8-.53*churn or 1)/placed) or 0
    if scale>0 then
      for i=1,proposals do
        local t=targets[i]
        dirty[key(t.gx/N,t.gy/N)]=true
      end
    end
    deposit(proposals,scale)
    placed=placed*scale
  end
  return removed * STEP * STEP, placed * STEP * STEP
end
-- Optional sink and sinkA are fractions of the undisturbed thickness at
-- B and A. fx,fy give the horizontal rolling direction (not velocity).
function M.press(ax,ay,az,bx,by,bz,width,load,slip,dirty,maxSpan,light,thickA,thickB,collect,sink,sinkA,fx,fy,throw)
  M.beginTransfer(thickA)
  local churn=sink and fx and fy and min(1,abs(throw or 0)) or 0
  local removed,placed=sweep(ax,ay,az,bx,by,bz,width,load,slip,dirty,nil,nil,nil,maxSpan,thickA,thickB,light,sink,sinkA,fx,fy,churn)
  local thrown=0
  if churn>0 and removed-placed>.00001 then
    -- Deposit a fan opposite the spinning tread's drive direction.
    -- Split it around the rut and charge only the volume that fits.
    local dist=(throw>0 and -1 or 1)*(.35+.56*churn)
    local x,y=bx+fx*dist,by+fy*dist
    local reach=.5*width+.12+.19*churn
    local vol=(removed-placed)*.46*churn
    for sign=-1,1,2 do
      local across=sign*reach
      local h=thickB or thickA or 1
      thrown=thrown+M.bank(x-fy*across*.12,y+fx*across*.12,bz,
        x-fy*across,y+fx*across,bz,.18+.18*churn,vol,min(.32,h*.82),dirty,h,h,'round')
    end
    placed=placed+thrown
  end
  local captured=M.settle(removed,placed,collect)
  return removed,placed,captured,thrown
end
function M.push(ax,ay,az,bx,by,bz,cutA,cutB,dirty,transport,maxSpan,thickA,thickB)
  local removed=sweep(ax,ay,az,bx,by,bz,0.38,0,0,dirty,cutA,cutB,transport,maxSpan,thickA,thickB)
  return removed
end

-- Return the actual volume received by the lattice, in cubic metres.
-- Limits are in metres above fresh snow. Taper the ceiling as well as
-- the gain to keep saturated banks round instead of flat-topped bars.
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
  deposit(n,scale)
  return placed*STEP*STEP*scale
end
return M
