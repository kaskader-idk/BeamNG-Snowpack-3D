-- Same load and tyre, different residence times on the same soil.
package.path='src/lua/ge/extensions/?.lua;'..package.path
local field=require('snowpack/field')
local bearing=require('snowpack/bearing')
local depth=.52
local function sample(old,dt,excess,z,width)
  return bearing.sample({.36,0,1,excess},0,0,z or -.12,0,depth,width or .4,
    3924,8,old,1,dt)
end
local function spinFor(fps,slip,seconds,velocity)
  field.reset()
  local dt=1/fps
  local old={x=0,y=-velocity*dt,z=0}
  local start=sample(old,0,slip)
  local result
  for i=1,seconds*fps do
    result=sample(old,dt,slip)
    assert(result.sink<=.995 and result.bed>0)
    assert(result.throw>=0 and result.throw<=1)
    old.dig=result.dig
  end
  return result,start
end
local after,start=spinFor(30,8,1,0)
assert(after.sink>start.sink+.12 and after.bed<start.bed-.06)
assert(after.throw>start.throw and after.dig>.7)
for _,fps in ipairs({5,10,15,60,120}) do
  local c=spinFor(fps,-8,1,0)
  assert(math.abs(c.sink-after.sink)<1e-8,'time or direction bias')
  assert(math.abs(c.throw-after.throw)<1e-8)
end
assert(spinFor(30,2,1,0).sink<after.sink)
assert(spinFor(30,8,1,8).sink<after.sink-.1)
assert(spinFor(30,8,60,0).sink<=.995)
local old={x=0,y=0,z=0,dig=after.dig}
local stopped=sample(old,.1,0)
assert(stopped.throw==0 and stopped.dig==0 and stopped.sink<start.sink)
assert(sample(old,.1,.4).throw==0)
assert(sample(old,0,8).dig==old.dig)
assert(sample(old,.5,8).dig==0 and sample(nil,.1,8).dig==0)
assert(sample(old,.1,8,depth+.1)==nil)
assert(sample(old,.1,8,depth+.01).throw==0)
assert(sample(old,.1,8,.35).bed>.35,'no cutting beyond tread')
-- Slipping on a level patch must actually displace new material after
-- the first stamp, then run out, without creating an ever deeper hole.
field.reset()
local state={x=0,y=0,z=0}
local dirty,removed,cast={},0,0
for i=0,80 do
  local s=sample(state,i==0 and 0 or .1,8)
  local cut,bank,_,thrown=field.press(0,0,0,0,0,0,.4,3924,8,dirty,5,false,depth,depth,nil,
    s.sink,state.sink,s.fx,s.fy,s.throw)
  assert(cut>=bank and bank>=thrown and thrown>=0)
  cast=cast+thrown
  if i>0 then removed=removed+cut end
  if i==80 then assert(cut<1e-6,'spinning on exhausted powder') end
  state.dig,state.sink=s.dig,s.sink
end
assert(removed>.005 and cast>.001 and field.displacement(0,0,0)>=-.995)
for sign=-1,1,2 do
  field.reset()
  local cut,banks,_,thrown=field.press(0,0,0,0,0,0,.4,3924,8,{},5,false,depth,depth,nil,.99,nil,0,1,sign)
  assert(thrown>.005 and banks>=thrown and banks<=cut)
  assert(field.displacement(.24,-sign*.88,0)>0 and field.displacement(.24,sign*.88,0)==0)
end
return string.format('PASS wheelspin 5-120 FPS, %.1f to %.1f cm remaining after 1s, %.1f L extra lifted, %.1f L cast, both directions, locked and airborne controls',
  start.bed*100,after.bed*100,removed*1000,cast*1000)
