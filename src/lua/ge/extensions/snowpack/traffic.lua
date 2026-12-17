-- Limit the number of sources and keep wheel histories strictly per vehicle.
local M={}
local body=require('snowpack/body')
local start='extensions.load("snowpackWheels") if snowpackWheels then snowpackWheels.setActive(true,true,true) end'
local stop='if snowpackWheels then snowpackWheels.setActive(false) end'
local tracked,wait,count={},0,0
local function nearer(a,b) return a.score<b.score end

function M.drop(id,gone)
  if not tracked[id] then return end
  local v=not gone and be and be:getObjectByID(id)
  if v then v:queueLuaCommand(stop) end
  tracked[id]=nil
  body.reset(id)
  count=count-1
  wait=0
end
function M.reset()
  for id in pairs(tracked) do M.drop(id) end
  wait=0
end
function M.get(id) return tracked[id] end
function M.count() return count end
function M.update(dt,player,p,ai)
  wait=wait-dt
  if wait>0 or not be.getObjectCount then return end
  local candidates,keep={},{}
  for i=0,be:getObjectCount()-1 do
    local v=be:getObject(i)
    if v and v:getID()~=player and v:getActive() and v:getJBeamFilename()~='unicycle'
      and (ai or v:getWheelCount()==0) then
      local q=v:getPosition()
      local d=(q.x-p.x)^2+(q.y-p.y)^2+(q.z-p.z)^2
      local id=v:getID()
      if d<(tracked[id] and 52^2 or 46^2) then
        candidates[#candidates+1]={v=v,id=id,score=d*(tracked[id] and .8 or 1)}
      end
    end
  end
  table.sort(candidates,nearer)
  for i=1,math.min(6,#candidates) do
    local c=candidates[i]
    keep[c.id]=true
    if not tracked[c.id] then
      tracked[c.id]={prev={},last=0}
      c.v:queueLuaCommand(start)
      count=count+1
    end
  end
  for id in pairs(tracked) do if not keep[id] then M.drop(id) end end
  wait=.35
end
return M
