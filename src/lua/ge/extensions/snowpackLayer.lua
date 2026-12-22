-- Snowpack 3D. Separate game-engine extension for Snow Anywhere! 1.3.1.
-- No replacements for game files, ground models or the original mod.
local M = {}
local roads = require('snowpack/roads')
local poles = require('snowpack/poles')
local traffic = require('snowpack/traffic')
local clumps = require('snowpack/clumps')
local powder = require('snowpack/powder')
local field = require('snowpack/field')
local granular = require('snowpack/granular')
local bearing = require('snowpack/bearing')
local body = require('snowpack/body')
local mesh = require('snowpack/mesh')
local surface = require('snowpack/surface')
local abs, min, max = math.abs, math.min, math.max
local ownPath = '/lua/ge/extensions/snowpackLayer.lua'
local basePath = '/lua/ge/extensions/snowWeather/core.lua'
local startWheels = 'extensions.load("snowpackWheels") if snowpackWheels then snowpackWheels.setActive(true,true) end'
local stopWheels = 'if snowpackWheels then snowpackWheels.setActive(false) end'
local active, suspended, failed = false, false, false
local interval, lifetime, targetCm, drag = 0, 600, nil, 1
local options={ploughed=false, poles=true, growth=false, rate=5}
local poleError=false
local weather, ai, grip = {}, false, 'easy'
local accumulated,initial,trafficReports=0,0,0
local function resetGrowth() accumulated=0 end
local configPath='/settings/snowpack3D.json'
local function automaticDepth(level)
  return 15 * (0.10 + 0.90 * (max(0,min(1,level)-0.24)/0.76)^1.42)
end
local vid, signature, centre, depth, roadStage
local viewRange=190
local prev, dirty, reports, presses, lastDrag = {}, {}, 0, 0, 0
local simClock, lastReport = 0, 0
local tyreCut,tyreBanks,tyreCarry,tyreThrown,ploughArea=0,0,0,0,0
local bodyReports,lastBody=0,0
local wheelPose,bodyPose
local function finite(n) return type(n)=='number' and n > -1e7 and n < 1e7 end

local function land(x,y,z,volume)
  return granular.land(x,y,z,volume,dirty)
end

-- The companion batches its collision changes until the map is ready.
-- Limit the guard to the actual rebuild, leave the engine API untouched,
-- and restore the parent's callback when the 3D layer goes away.
local shared, prior, guard
local function detach()
  if shared and shared.safeCall == guard then shared.safeCall = prior end
  shared, prior, guard = nil, nil, nil
end

local function release()
  wheelPose,bodyPose=nil,nil
  granular.hold()
  ploughArea=0
  bodyReports,lastBody=0,0
  traffic.reset()
  body.reset()
  clumps.reset()
  local id = vid
  vid, prev, centre, lastDrag = nil, {}, nil, 0
  if id and be then
    local v = be:getObjectByID(id)
    if v then v:queueLuaCommand(stopWheels) end
  end
end

local function stop(full)
  active, signature, dirty = false, nil, {}
  detach()
  release()
  roads.reset()
  poles.reset(full)
  poleError=false
  field.reset()
  mesh.reset(full)
end

local function fault(err)
  failed = true
  log('E','snowpackLayer','Stopped 3D layer: '..tostring(err))
  pcall(stop, false)
end

local function attach()
  local helpers = require('snowWeather/util')
  local original = assert(helpers.safeCall, 'missing collision callback')
  local function protectedCall(label, fn, ...)
    if label == 'collision reload' and active and guard == protectedCall then
      local ok, err = pcall(function() mesh.beforeCollision() clumps.beforeCollision() poles.hide(true) end)
      if not ok then fault(err) end
      local result,detail=original(label,fn,...)
      if ok then
        local restored,msg=pcall(function()
          if mesh.afterCollision then mesh.afterCollision() end
          poles.hide(false)
        end)
        if not restored then fault(msg) end
      end
      return result,detail
    end
    return original(label,fn,...)
  end
  shared, prior, guard = helpers, original, protectedCall
  helpers.safeCall = protectedCall
end

local function configuration()
  if suspended or failed or not (snowWeather_core and be and scenetree.MissionGroup) then return end
  if not (FS:fileExists(ownPath) and FS:fileExists(basePath)) then return end
  -- Read the same loaded settings table as the parent mod. No writes, UI
  -- events, or update checks. Wait for the parent to apply the actual snow.
  local s = require('snowWeather/settings').values
  local ground = require('snowWeather/ground')
  if not (s and s.modEnabled and s.enabled and ground.appliedStage() >= 4) then return end
  weather=s
  grip=s.snowGrip=='real' and 'real' or s.snowGrip=='tyres' and 'tyres' or 'easy'
  local nextAI=options.ai==true or (options.ai==nil and s.aiVehicles==true)
  if ai~=nextAI then traffic.reset() ai=nextAI end
  local level = min(1, tonumber(s.snowLevel) or 0)
  if level < 0.23 or targetCm == 0 then return end
  local roads = snowWeather_nature and snowWeather_nature.getRoadStage() or 0
  -- The parent's material stage can lag a level switch. Its explicit
  -- road mode controls the 3D cover, independent of DecalRoad timing.
  if s.roadMode=='snow' then roads=5
  elseif s.roadMode=='clear' then roads=0
  elseif s.roadMode=='ploughed' then roads=min(2,roads) end
  local amount = (targetCm or automaticDepth(level))*0.01
  lifetime = min(1800, max(10, tonumber(s.trackSeconds) or 600))
  return amount, roads
end

local function sync()
  local metres, stage = configuration()
  if not metres then
    if active then stop(false) end
    return
  end
  local id = string.format('%.4f-%d-%d', metres, stage,options.ploughed and 1 or 0)
  if id ~= signature then
    if active then stop(false) end
    attach()
    roads.prepare(options.ploughed)
    initial,trafficReports=metres,0
    resetGrowth()
    mesh.start(metres, stage, viewRange)
    active, signature, depth, roadStage = true, id, metres, stage
    reports, presses, lastDrag = 0, 0, 0
    tyreCut,tyreBanks,tyreCarry,tyreThrown,ploughArea=0,0,0,0,0
    log('I','snowpackLayer',string.format('3D cover %.1f cm, road stage %d', metres*100, stage))
  end
end

-- Vehicle Lua messages arrive before the current physics step completes.
-- Apply the actual origin delta immediately before drawing. Never advance
-- forces or the persistent field past the position of the vehicle.
local function lagging(id,origin)
  -- Keep immediate feedback when vehicle and GE are already in sync,
  -- especially at rest where suspension support must not wait a frame.
  if not (active and vid and id==vid and centre and type(origin)=='table'
      and finite(origin[1]) and finite(origin[2])) then return false end
  return (origin[1]-centre.x)^2+(origin[2]-centre.y)^2>.025^2
end
local function align(v,packet,origin,stride)
  if type(origin)~='table' or not (finite(origin[1]) and finite(origin[2]) and finite(origin[3])) then return end
  local p=v:getPosition()
  local dx,dy,dz=p.x-origin[1],p.y-origin[2],p.z-origin[3]
  if dx*dx+dy*dy>64 or abs(dz)>1.3 then return end
  for i=1,#packet,stride do
    if finite(packet[i+1]) and finite(packet[i+2]) and finite(packet[i+3]) then
      packet[i+1],packet[i+2],packet[i+3]=packet[i+1]+dx,packet[i+2]+dy,packet[i+3]+dz
    end
  end
end
local function contacts(id, packet, origin)
  local other=traffic.get(id)
  if not active or not vid or (id~=vid and not other) or type(packet) ~= 'table' or #packet%7 ~= 0 or #packet > 448 then return end
  local v = be:getObjectByID(id)
  if not v then return end
  local now, forces, metres, peak = {}, {}, {}, 0
  local probes=not other and type(packet.tyres)=='table' and packet.tyres
  local beds={}
  local history=other and other.prev or prev
  align(v,packet,origin,7)
  local elapsed=simClock-(other and other.last or lastReport)
  if elapsed>0.32 then history={} end
  local speed=v.getVelocity and vec3(v:getVelocity()):length() or 0
  local span=min(10,max(5,speed*elapsed*1.3+0.5))
  if other then other.last,trafficReports=simClock,trafficReports+1
  else lastReport, reports = simClock, reports+1 end
  for i = 1, #packet, 7 do
    local wheel, x, y, z, width, load, slip = packet[i],packet[i+1],packet[i+2],packet[i+3],packet[i+4],packet[i+5],packet[i+6]
    if finite(wheel) and wheel%1==0 and finite(x) and finite(y) and finite(z)
      and finite(width) and finite(load) and load>30 and finite(slip) then
      local probe=probes and probes[wheel]
      -- The parent's deep ground model can already sink a loaded tyre
      -- 12 cm below the collision plane. Keep this allowance wheel-only.
      local h, mask = surface.contact(x,y,z,probe and depth or nil,probe and .22 or nil)
      if h then
        local old = history[wheel]
        local distance = old and ((x-old.x)^2+(y-old.y)^2) or 0
        if old and (distance > span*span or abs(h-old.z)>1.8) then old = nil end
        local cover=depth*powder.factor(x,y)*mask
        local contact=probe and bearing.sample(probe,x,y,z,h,cover,width,load,slip,old,drag,elapsed)
        if not probe or contact then
          if not other and mesh.confirm then mesh.confirm(x,y,h) end
          local fresh = field.looseness(x,y,h)
          if contact then
            beds[#beds+1]=string.format('[%d]={%.4f,%.4f,%.4f,%.5f,%.5f,%.5f,%.4f,%.4f}',
              wheel,x,y,contact.bed,contact.rolling,contact.gradeX,contact.gradeY,contact.sink,contact.capacity)
          end
          metres[#metres+1]=string.format('[%d]=%.4f',wheel,cover)
          local strength = min(1,cover/0.15) * drag * (0.08 + 0.92*fresh)
          if strength>0 then
            -- The physics hook already provides drag for supported tyres.
            if not contact then forces[#forces+1] = string.format('[%d]=%.4f',wheel,strength) end
            peak = max(peak,strength)
          end
          -- A briefly unloaded tyre leaves a shallower mark. Keep its load
          -- reference with this vehicle's contact, so a gap resets it and
          -- other vehicles with the same wheel number cannot affect it.
          local reference=old and max(load,old.load*(1-elapsed)) or load
          local excess=contact and finite(probe[4]) and abs(probe[4]) or slip
          local stride=contact and speed>.10 and .004 or .025
          -- The sender already limits wheelspin to the contact cadence.
          -- A second time gate would drop short intervals at uneven FPS.
          if not old or distance > stride^2 or (excess>.7 and simClock>old.time)
              or simClock-old.time > min(1,lifetime*0.02) then
            local a = old or {x=x, y=y, z=h}
            local function collect(volume)
              return clumps.contact(wheel,x,y,h,width,slip,cover,fresh,volume)
            end
            local throw=contact and finite(probe[4]) and (probe[4]<0 and -contact.throw or contact.throw) or 0
            local cut,banks,captured,thrown=field.press(a.x,a.y,a.z,x,y,h,width,load,excess,dirty,span,load<.55*reference,
              a.cover or cover,cover,not other and collect,contact and contact.sink,a.sink,
              contact and contact.fx,contact and contact.fy,throw)
            tyreThrown=tyreThrown+thrown
            tyreCut,tyreBanks,tyreCarry=tyreCut+cut,tyreBanks+banks,tyreCarry+captured
            presses = presses+1
            local stamp={x=x, y=y, z=h, time=simClock, load=reference, cover=cover,sink=contact and contact.sink}
            if old and not other and distance>.0025 then
              stamp.dx,stamp.dy=x-old.x,y-old.y
              stamp.width=width
              stamp.rut=contact and contact.sink or -field.displacement(x,y,h)
            end
            now[wheel]=stamp
          else
            if not other then clumps.contact(wheel,x,y,h,width,slip,cover,fresh,0) end
            old.load=reference
            now[wheel] = old
          end
          if contact then now[wheel].dig=contact.dig end
        end
      end
    end
  end
  if other then other.prev=now else prev, lastDrag = now, peak end
  v:queueLuaCommand('if snowpackWheels then snowpackWheels.resistance({'..table.concat(forces,',')..
    '},{'..table.concat(metres,',')..'},"'..grip..'",{'..table.concat(beds,',')..'}) end')
end

function M.receive(id, packet,origin)
  if lagging(id,origin) then
    wheelPose={id,packet,origin}
    return
  end
  if id==vid then wheelPose=nil end
  local ok, err = pcall(contacts,id,packet,origin)
  if not ok then fault(err) end
end

local function underside(id,packet,origin)
  if not active or not vid or (id~=vid and not traffic.get(id)) or type(packet)~='table' or #packet>1024 then return end
  local v=be:getObjectByID(id)
  if not v then return end
  align(v,packet,origin,4)
  local _,heights,section=body.receive(packet,depth,dirty,simClock,id,id==vid and clumps.sweep)
  if id==vid then
    granular.hold(packet,heights)
    ploughArea=section or 0
    bodyReports,lastBody=bodyReports+1,simClock
  end
  if heights then
    local points={}
    for node,z in pairs(heights) do
      if finite(node) and finite(z) then points[#points+1]=string.format('[%d]=%.4f',node,z) end
    end
    local area=id==vid and ploughArea*drag or 0
    v:queueLuaCommand('if snowpackWheels then snowpackWheels.support({'..table.concat(points,',')..'},'..string.format('%.5f',area)..') end')
  end
end
function M.receiveBody(id,packet,origin)
  if lagging(id,origin) then
    bodyPose={id,packet,origin}
    return
  end
  if id==vid then bodyPose=nil end
  local ok,err=pcall(underside,id,packet,origin)
  if not ok then fault(err) end
end

local function tick(dt, sim)
  if failed or suspended then return end
  interval = interval - (dt or 0)
  if interval <= 0 then
    interval = 0.25
    sync()
  end
  if not active then return end
  sim = max(0,sim or 0)
  simClock = simClock+sim
  if options.growth and weather.snowfall and sim>0 then
    local factor=max(0,min(1,tonumber(weather.intensity) or .45))
    accumulated=min(2-initial,accumulated+sim*factor*options.rate/6000)
    local grown=initial+accumulated
    if grown-depth>=.00999 or (grown>=2 and depth<2) then
      depth=grown
      mesh.setDepth(depth)
    end
  end
  field.advance(sim, lifetime)
  local v = be:getPlayerVehicle(0)
  if not v then
    stop(false)
    return
  end
  local id = v:getID()
  if vid ~= id then
    release()
    vid = id
    v:queueLuaCommand(startWheels)
  end
  local p = v:getPosition()
  if not (finite(p.x) and finite(p.y) and finite(p.z)) then return end
  if centre and (abs(centre.z-p.z)>2.5 or (centre.x-p.x)^2+(centre.y-p.y)^2>225) then
    -- Teleported or changed decks. Reprobe the ground, retain tyre history.
    mesh.start(depth,roadStage,viewRange)
    traffic.reset()
    prev = {}
    wheelPose,bodyPose=nil,nil
    body.reset()
    clumps.reset()
  end
  centre = {x=p.x,y=p.y,z=p.z}
  -- Keep the order of the combined vehicle packet. A blade or bumper
  -- opens the path before the tyres sample it, including in reverse.
  local hull,wheels=bodyPose,wheelPose
  bodyPose,wheelPose=nil,nil
  if hull and hull[1]==id then underside(id,hull[2],hull[3]) end
  if wheels and wheels[1]==id then contacts(id,wheels[2],wheels[3]) end
  traffic.update(dt or 0,vid,p,ai)
  mesh.update(p.x,p.y,p.z,dirty,dt,sim,prev,simClock,lastReport)
  if options.poles and viewRange>0 and not poleError then
    local ok,err=pcall(poles.update,p,viewRange)
    if not ok then
      poleError=true
      poles.reset(false)
      log('E','snowpackLayer','Snow poles disabled: '..tostring(err))
    end
  end
  local snowfall=weather.snowfall and min(1,max(0,tonumber(weather.intensity) or .45)) or 0
  clumps.update(v,sim,land,snowfall)
end

-- BeamNG invokes onUpdate before the physics step. Submit the surface and
-- attachments together after physics, using the same pose as the renderer.
function M.onPreRender(dtReal, dtSim)
  local ok, err = pcall(tick,dtReal,dtSim)
  if not ok then fault(err) end
end

function M.status()
  local count, builds, farCount, queued, trailCount, tris, core = mesh.stats()
  local blocks,flow=granular.stats()
  local attached,airborne=0,0
  if clumps.inventory then attached,airborne=clumps.inventory() end
  local _,_,_,front=body.balance(vid)
  return {frontVolume=front or 0,ploughArea=ploughArea,flowBlocks=blocks,flowVolume=flow,attached=attached,airborne=airborne,active=active, traffic=traffic.count(), trafficReports=trafficReports, coreReady=core, triangles=tris, meshes=count, builds=builds, reports=reports, presses=presses,
    poles=poles.status(),canopy=require('snowpack/trees').status(),panels=clumps.status and clumps.status(),
    range=viewRange, clumps=clumps.count(), bodyPresses=body.count(), bodyReports=bodyReports, distant=farCount or 0, queued=queued or 0, trails=trailCount or 0,
    tyreVolume={cut=tyreCut,banks=tyreBanks,packed=tyreCut-tyreBanks-tyreCarry,carried=tyreCarry,thrown=tyreThrown},
    lastDrag=lastDrag, tiles=field.count(), depthCm=active and depth*100 or 0, failed=failed}
end

-- Optional per-session overrides from the GE Lua console.
-- Keep the console probe available without formatting a log message
-- or copying per-wheel telemetry on each simulation step.
function M.diagnose()
  local s=M.status()
  local moved,placed,packed,front=body.balance(vid)
  log('I','snowpackLayer',string.format(
    'diag active=%s packets=%d lastAt=%.2f moved=%.4f placed=%.4f net=%.4f wave=%.4f bodyPresses=%d tiles=%d depth=%.1fcm area=%.3f thrown=%.4f flow=%.4f',
    tostring(s.active),bodyReports,lastBody,moved,placed,packed,front,s.bodyPresses,s.tiles,
    s.depthCm,s.ploughArea,s.tyreVolume.thrown,s.flowVolume))
  return s
end

function M.setRange(metres)
  if not finite(metres) then return end
  local r=metres<=0 and 0 or min(260,max(65,metres))
  if r==viewRange then return end
  viewRange=r
  if r==0 then poles.reset(false) end
  if active then mesh.start(depth,roadStage,viewRange) end
end
function M.setDepth(cm)
  if finite(cm) then
    targetCm = min(100,max(0,cm))
    interval = 0
  end
end
-- Persistent UI setting is separate from the parent's file. By default
-- keep the original stage-based depth until a manual depth is chosen.
function M.getSnowDepth()
  if targetCm~=nil then return targetCm end
  local level=snowWeather_core and tonumber(require('snowWeather/settings').values.snowLevel) or 1
  return math.floor(automaticDepth(level>=0.23 and level or 1)+0.5)
end
local function save()
  jsonWriteFile(configPath,{depthCm=targetCm,ai=options.ai,ploughed=options.ploughed,poles=options.poles,
    growth=options.growth,rate=options.rate},true)
end
function M.getOptions()
  local s=snowWeather_core and require('snowWeather/settings').values or {}
  return {depth=M.getSnowDepth(),current=active and math.floor(depth*100+.5) or 0,
    ai=options.ai==true or (options.ai==nil and s.aiVehicles==true),
    ploughed=options.ploughed,poles=options.poles,growth=options.growth,rate=options.rate}
end
function M.setOption(name,value)
  if name=='rate' and finite(value) then options.rate=min(60,max(1,math.floor(value+.5)))
  elseif name=='poles' and type(value)=='boolean' then
    options.poles,poleError=value,false
    if not value then poles.reset(false) end
  elseif (name=='ai' or name=='ploughed' or name=='growth') and type(value)=='boolean' then options[name]=value
  else return M.getOptions() end
  interval=0
  save()
  return M.getOptions()
end
function M.setSnowDepth(cm)
  if not finite(cm) then return end
  M.setDepth(math.floor(cm+0.5))
  save()
  return targetCm
end
function M.setDrag(value)
  if finite(value) then drag = min(1,max(0,value)) end
end
local function restart()
  failed, suspended, interval = false, false, 0
end
local function cleanup()
  suspended = true
  stop(true)
end
function M.onExtensionLoaded()
  setExtensionUnloadMode(M, 'manual')
  mesh.reset(true)
  clumps.reset()
  if jsonReadFile and FS:fileExists(configPath) then
    local ok,s=pcall(jsonReadFile,configPath)
    if ok and type(s)=='table' then
      if finite(s.depthCm) then M.setDepth(s.depthCm) end
      if type(s.ai)=='boolean' then options.ai=s.ai end
      options.ploughed=s.ploughed==true
      options.poles=s.poles~=false
      options.growth=s.growth==true
      if finite(s.rate) then options.rate=min(60,max(1,math.floor(s.rate+.5))) end
    end
  end
  restart()
  log('I','snowpackLayer','Snowpack 3D loaded')
end
function M.onVehicleDestroyed(id)
  traffic.drop(id,true)
  if vid==id then
    wheelPose,bodyPose=nil,nil
    granular.hold()
    ploughArea=0
    bodyReports,lastBody=0,0
    traffic.reset()
    vid, prev, centre, lastDrag = nil, {}, nil, 0
    body.reset()
    clumps.reset()
  end
end
function M.onVehicleResetted(id)
  traffic.drop(id)
  if id==vid then
    release()
    if active then mesh.start(depth,roadStage,viewRange) end
  end
end
M.onVehicleSpawned = M.onVehicleResetted
function M.onModDeactivated()
  if not FS:fileExists(ownPath) or not FS:fileExists(basePath) then stop(true) end
end
function M.onModActivated() failed, interval = false, 0 end
M.onClientPreStartMission = cleanup
M.onClientPostStartMission = restart
M.onClientEndMission = cleanup
M.onEditorActivated = cleanup
M.onEditorDeactivated = restart
M.onExtensionUnloaded = cleanup
return M
