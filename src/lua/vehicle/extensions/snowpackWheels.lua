-- Snowpack: player vehicle contact samples and local rolling resistance.
local M = {}
local interval, timeout = 1 / 30, 0.18
local active, anyGround, untilSample, age = false, false, 0, timeout
local snow, touching, strength = {}, {}, {}
local abs, min, sqrt = math.abs, math.min, math.sqrt
local underside, bodyTimer, bodySent, parked = {}, 0, false, false

local function finite(n)
  return type(n) == "number" and n > -1e8 and n < 1e8
end

local function anchor(origin)
  if origin and finite(origin.x) and finite(origin.y) and finite(origin.z) then
    return string.format(",{%.4f,%.4f,%.4f}",origin.x,origin.y,origin.z)
  end
  return ""
end

local function send(data,origin)
  obj:queueGameEngineLua(string.format(
    "if snowpackLayer and snowpackLayer.receive then snowpackLayer.receive(%d,{%s}%s) end",
    obj:getID(), data, anchor(origin)))
end

local function sendBody(data,origin)
  obj:queueGameEngineLua(string.format(
    "if snowpackLayer and snowpackLayer.receiveBody then snowpackLayer.receiveBody(%d,{%s}%s) end",
    obj:getID(), data, anchor(origin)))
  bodySent = data ~= ""
end

local function bladeName(s)
  if type(s)~="string" then return false end
  s = string.lower(s)
  return s:find("plow",1,true) or s:find("plough",1,true) or s:find("pflug",1,true)
    or s:find("snow[_%- ]?blade") or s:find("dozer[_%- ]?blade")
end
local function bladePart(node)
  if bladeName(node.partOrigin) or bladeName(node.partPath)
      or bladeName(node.name) or bladeName(node.group) then return true end
  if type(node.group)=="table" then
    for k,g in pairs(node.group) do if bladeName(g) or bladeName(k) then return true end end
  end
end

-- Select low, collidable JBeam nodes once in vehicle-local rest coordinates.
-- Sampling their live world positions then follows pitch, roll and damage.
local function findUnderside()
  local nodes = v and v.data and v.data.nodes
  if not nodes then return {} end
  local skip, bins, candidates, result = {}, {}, {}, {}
  local blade, left, right = {}, math.huge, -math.huge
  for _, w in pairs(wheels and wheels.wheels or {}) do
    if w.node1 then skip[w.node1] = true end
    if w.node2 then skip[w.node2] = true end
    for _, cid in pairs(w.nodes or {}) do skip[cid] = true end
  end
  for _, node in pairs(nodes) do
    local p, id = node.pos, node.cid
    if p and finite(id) and not skip[id] and not node.wheelID and not node.fixed
      and node.collision ~= false and node.staticCollision ~= false
      and finite(p.x) and finite(p.y) and finite(p.z) then
      if bladePart(node) then
        blade[#blade+1] = node
        left, right = math.min(left,p.x),math.max(right,p.x)
      else
        local col = math.floor(p.x / 0.32)
        local key = col * 1048576 + math.floor(p.y / 0.68)
        if not bins[key] or bins[key].z > p.z then
          bins[key] = {id=id, z=p.z, col=col}
        end
      end
    end
  end
  -- Sample the actual cutting edge before the chassis, even if the plow
  -- is lifted at spawn. Negative packet IDs encode blade nodes incl. cid 0.
  if #blade>0 then
    local edge = {}
    local scale = min(15/math.max(.01,right-left),1/.22)
    for _,node in ipairs(blade) do
      local p = node.pos
      local bin = math.floor((p.x-left)*scale+.5)
      local other = edge[bin]
      if not other or p.z < other.pos.z or (p.z==other.pos.z and p.y<other.pos.y) then
        edge[bin] = node
      end
    end
    for i=0,15 do if edge[i] then result[#result+1] = -1-edge[i].cid end end
  end
  for _, node in pairs(bins) do candidates[#candidates+1] = node end
  table.sort(candidates, function(a,b) return a.z < b.z or (a.z == b.z and a.id < b.id) end)
  -- Keep the lowest node in each transverse strip before adding extra
  -- longitudinal samples. A low differential must not stand in for the floor.
  local seen = {}
  for pass = 1, 2 do
    for _, node in ipairs(candidates) do
      if #result >= 24 or node.z > candidates[1].z + 0.42 then break end
      if (pass == 1 and not seen[node.col]) or (pass == 2 and seen[node.col] ~= node.id) then
        result[#result+1] = node.id
        if pass == 1 then seen[node.col] = node.id end
      end
    end
  end
  return result
end

local function sampleBody(dt)
  if #underside == 0 then return end
  local vel = obj:getVelocity()
  local stationary = vel:squaredLength() < 0.01
  -- Leave the slow parked cadence immediately when the vehicle moves.
  if parked and not stationary then bodyTimer = 0 end
  parked = stationary
  if bodyTimer > 0 then bodyTimer = bodyTimer - dt end
  if bodyTimer > 1e-8 then return end
  local rate = stationary and 0.20 or underside[1]<0 and 1/30 or 1/15
  bodyTimer = math.max(0,bodyTimer + rate)
  local origin, parts = obj:getPosition(), {}
  for _, cid in ipairs(underside) do
    local p = obj:getNodePosition(cid<0 and -1-cid or cid)
    if p and p:squaredLength() < 1600 then
      p = p + origin
      if finite(p.x) and finite(p.y) and finite(p.z) then
        parts[#parts+1] = string.format("%d,%.4f,%.4f,%.4f",cid,p.x,p.y,p.z)
      end
    end
  end
  if #parts>0 then
    local dir = obj.getDirectionVector and obj:getDirectionVector()
    if dir and finite(dir.x) and finite(dir.y) then
      parts[#parts+1] = string.format("fx=%.5f,fy=%.5f",dir.x,dir.y)
    end
    if finite(vel.x) and finite(vel.y) then
      parts[#parts+1] = string.format("vx=%.3f,vy=%.3f",vel.x,vel.y)
    end
  end
  sendBody(table.concat(parts,","),origin)
end

local function reset()
  if next(touching) then send("") end
  if bodySent then sendBody("") end
  bodyTimer, parked = 0, false
  touching, strength, untilSample, age = {}, {}, 0, timeout
end

function M.setActive(enabled,acceptAllGround)
  enabled = enabled == true
  acceptAllGround = acceptAllGround == true
  if enabled == active and anyGround == acceptAllGround then return end
  reset()
  active, anyGround = enabled, acceptAllGround
  underside = active and findUnderside() or {}
  snow = {}
  if active and particles and particles.getMaterialsParticlesTable then
    for id, mat in pairs(particles.getMaterialsParticlesTable()) do
      local name = string.upper(mat.name or "")
      if name == "SNOW" or name == "SNOWBANK" then snow[id] = true end
    end
  end
end

-- Only accept feedback for still-loaded wheels. Missing entries mean zero drag.
function M.resistance(values)
  if not active or type(values) ~= "table" then return end
  strength, age = {}, 0
  for index, value in pairs(values) do
    if touching[index] and finite(value) and value > 0 then
      strength[index] = min(1, value)
    end
  end
end

local function loaded(w)
  return w and not w.isBroken and w.node1 and w.node2 and finite(w.downForceRaw)
    and w.downForceRaw > 30 and (anyGround or snow[w.contactMaterialID1] or snow[w.contactMaterialID2])
end

-- A tyre alternates between its two tread edges. Project the contacting node
-- into the centre plane to prevent side-to-side jitter on successive frames.
local function patch(w)
  local a, b = obj:getNodePosition(w.node1), obj:getNodePosition(w.node2)
  local mid, axis = (a + b) * 0.5, (b - a):normalized()
  if abs(axis.z) > 0.94 or axis:squaredLength() < 0.9 then return end
  -- The axle midpoint and rim centre can differ on offset wheels.
  -- Follow the JBeam pressure-wheel construction and rim deposits.
  local def = v and v.data and v.data.wheels and v.data.wheels[w.wheelID]
  if def then
    if finite(def.hubWidth) and def.hubWidth>0 then
      if def.offsetFromNode==1 then mid=a+axis*(def.hubWidth*.5)
      elseif def.offsetFromNode==2 then mid=b-axis*(def.hubWidth*.5) end
    end
    if finite(def.wheelOffset) and def.wheelOffset~=0 then mid=mid+axis*def.wheelOffset end
  end
  local radius = w.dynamicRadius or w.radius
  if not finite(radius) or radius <= 0 then return end
  if w.lastTreadContactNode then
    local offset = (obj:getNodePosition(w.lastTreadContactNode) - mid):projectToOriginPlane(axis)
    if offset.z < -0.3 * radius and offset:squaredLength() < 2.25 * radius * radius then
      return mid + offset
    end
  end
  -- At spawn or after a reset the engine may report load before the first
  -- collision node. Use the current compressed radius, without any lookahead.
  return mid + vec3(0, 0, -1):projectToOriginPlane(axis):normalized() * radius
end

local function resist(w, fraction, dt, vehicleVelocity)
  local hub = (obj:getNodeVelocityVector(w.node1) + obj:getNodeVelocityVector(w.node2)) * 0.5
  local speed = sqrt(hub.x * hub.x + hub.y * hub.y)
  if not finite(speed) or speed <= 0.2 or hub.x * vehicleVelocity.x + hub.y * vehicleVelocity.y <= 0 then return end
  -- Full-depth powder costs at most 4% of wheel load, capped even on impacts.
  -- Split the opposing force across the axle so it adds no tyre spin torque.
  local drag = min(240, w.downForceRaw * 0.04) * fraction * min(1, (speed - 0.2) / 3)
  local force = vec3(hub.x, hub.y, 0) * (-0.5 * drag / speed)
  local duration = min(dt, 0.05)
  obj:applyForceVectorTime(w.node1, force, duration)
  obj:applyForceVectorTime(w.node2, force, duration)
end

function M.updateGFX(dt)
  if not active then return end
  if not (playerInfo and playerInfo.firstPlayerSeated and wheels and wheels.wheels) then
    if next(touching) or bodySent then reset() end
    return
  end
  if not finite(dt) or dt <= 0 then return end
  sampleBody(dt)
  age, untilSample = age + dt, untilSample - dt
  local list = wheels.wheels
  local changed = false
  for index in pairs(touching) do
    if not loaded(list[index]) then
      touching[index], strength[index], changed = nil, nil, true
    end
  end
  local velocity
  if age < timeout and next(strength) then
    local v = obj:getVelocity()
    if v.x * v.x + v.y * v.y > 0.04 then velocity = v end
  end
  for index, w in pairs(list) do
    if loaded(w) then
      if not touching[index] then touching[index], changed = true, true end
      if velocity and strength[index] then resist(w, strength[index], dt, velocity) end
    end
  end
  -- Also send changes immediately, including an empty packet after takeoff.
  if not changed and (untilSample > 0 or not next(touching)) then return end
  untilSample = changed and interval or (untilSample % interval)
  if untilSample < 1e-8 then untilSample = interval end
  local origin, data = obj:getPosition(), {}
  for index in pairs(touching) do
    local w = list[index]
    local pos = patch(w)
    if pos then
      pos = origin + pos
      if finite(pos.x) and finite(pos.y) and finite(pos.z) then
        local width = finite(w.tireWidth) and w.tireWidth > 0 and min(w.tireWidth, 1.5) or 0.2
        local slip = finite(w.lastSlip) and abs(w.lastSlip) or 0
        data[#data + 1] = string.format("%d,%.4f,%.4f,%.4f,%.3f,%.1f,%.2f",
          index, pos.x, pos.y, pos.z, width, w.downForceRaw, slip)
      end
    end
  end
  send(table.concat(data, ","),origin)
end

M.onReset = reset
M.onSetClusterPosRelRot = reset
M.onPlayersChanged = reset
M.onExtensionUnloaded = reset
return M
