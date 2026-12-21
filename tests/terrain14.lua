-- Run from project root with Lua 5.1/LuaJIT. No BeamNG installation needed.
package.path='src/lua/ge/extensions/?.lua;'..package.path
local abs,max,min=math.abs,math.max,math.min
function vec3(x,y,z)
  return {x=x,y=y,z=z,set=function(p,a,b,c) p.x,p.y,p.z=a,b,c end}
end
local function close(a,b) return abs(a-b)<.00001 end
local function zero() return 0 end
local function sky() end
-- Four straight sides share vertex pairs, but a corner needs independent
-- normals. Also check that a hole and a subsequent refill reuse no stale IDs.
do
  local edges=require('snowpack/edges')
  local pool={part={verts={}},draw={},base={}}
  for i=1,16 do
    pool.part.verts[i]={x=(i-1)%4,y=math.floor((i-1)/4),z=.3}
    pool.base[i]=0
    if i<=9 then pool.draw[i]=true end
  end
  for _,solid in ipairs({true,false,true}) do
    pool.draw[5]=solid
    local wall=edges.close(pool,3)
    assert(#wall.verts==(solid and 32 or 48) and #wall.faces==(solid and 72 or 96))
    for i=1,#wall.faces,3 do
      local a,b,c=wall.faces[i].v+1,wall.faces[i+1].v+1,wall.faces[i+2].v+1
      local p,q,r=wall.verts[a],wall.verts[b],wall.verts[c]
      local dx,dy,dz=q.x-p.x,q.y-p.y,q.z-p.z
      local nx=dy*(r.z-p.z)-dz*(r.y-p.y)
      local ny=dz*(r.x-p.x)-dx*(r.z-p.z)
      assert(nx*wall.normals[a].x+ny*wall.normals[a].y<0,'skirt winding')
    end
  end
end
local ground,roof,rays=zero,sky,0
function castRayStatic(pt,d,len)
  rays=rays+1
  local function at(z)
    if not z then return len end
    local dist=(z-pt.z)/d.z
    return dist>=0 and min(dist,len) or len
  end
  return min(at(ground(pt.x,pt.y)),at(roof(pt.x,pt.y)))
end
local objects,world,builds={}, {}, 0
local dirtyFaces,bridges=0,0
function createObject(kind)
  local o={children={},fields={}}
  function o:registerObject(name)
    if name~='' then objects[name]=self self.name=name end
  end
  function o:setField(k,l,v) self.fields[k..l]=v end
  function o:getField(k,l) return self.fields[k..l] end
  function o:setHidden(v) self.hidden=v end
  function o:addObject(c) self.children[c]=true c.parent=self end
  function o:delete()
    if self.name then objects[self.name]=nil end
    if self.parent then self.parent.children[self]=nil end
    for c in pairs(self.children) do c:delete() end
    world[self]=nil
  end
  function o:createMesh(data)
    world[self]=true
    builds=builds+1
    local part=data[1][1]
    self.z=nil
    if #part.verts==81 and part.verts[1].x==0 and part.verts[1].y==0 then
      self.z=part.verts[41].z
    end
    for _,q in ipairs(data[1]) do
      assert(objects[q.material],q.material)
      assert(#q.faces%3==0 and #q.faces>0)
      assert(#q.verts==#q.uvs and #q.verts==#q.normals)
      if q.material=='Snowpack3DRoadSlush' then dirtyFaces=dirtyFaces+1 end
      for i=1,#q.faces,3 do
        local a,b,c=q.verts[1+q.faces[i].v],q.verts[1+q.faces[i+1].v],q.verts[1+q.faces[i+2].v]
        assert(a and b and c)
        assert(a.z>-100 and a.z<100)
        assert((b.x-a.x)*(c.y-a.y)-(b.y-a.y)*(c.x-a.x)<.00001)
        if a.z>4 then bridges=bridges+1 end
      end
    end
  end
  return o
end
scenetree={findObject=function(n) return objects[n] end,findClassObjects=function(k)
  if k=='Material' then return {'tree','road'} else return {} end end,MissionGroup=createObject('group')}
local s=require('snowpack/surface')
local mesh=require('snowpack/mesh')
local field=require('snowpack/field')
local roads=require('snowpack/roads')
local edges=require('snowpack/edges')
s.prepare(5)
local function sample(x0,y0,step,n,hint)
  local b,p,c={},{},{}
  for j=0,n do
    for i=0,n do
      local h,m=s.probe(x0+i*step,y0+j*step,hint,4.75)
      b[j*(n+1)+i+1],p[j*(n+1)+i+1]=h,m*.75
    end
  end
  s.repair(b,p,c,n,step,x0,y0,.75)
  return b,p,c
end
for _,kind in ipairs({'tree','pit','missing'}) do
  ground=function(x,y)
    if abs(x-.2)<.39 and abs(y-.2)<.39 then
      if kind=='tree' then return 3 elseif kind=='pit' then return -2 else return end
    end
    return .1*x-.07*y
  end
  for _,x in ipairs({-3.2,-1.6,0}) do
    for _,y in ipairs({-3.2,-1.6,0}) do
      local b,p,c=sample(x,y,.4,8,.35)
      for i=1,64 do assert(c[i],kind..' hole '..x..' '..y..' at '..i) end
    end
  end
end
-- A bridge has real deck underneath its railing, then a drop into water.
-- No valid sample may be extrapolated beyond that deck.
do
  ground=function(x,y) if x<=.01 then return .02*y end return -2 end
  roof=function(x,y) if abs(x)<.01 then return .95+.02*y end end
  local h,_,cells=sample(-1.6,-1.6,.4,8,.35)
  for j=0,7 do
    assert(close(h[j*9+5],.02*(-1.6+.4*j)))
    assert(cells[j*8+4] and not cells[j*8+5])
  end
  roof=sky
end
ground=function(x,y) return x+y>0.15 and 2 or 0 end
local b,p,c=sample(-1.6,-1.6,.4,8,.5)
local dx,dy=edges.round(b,p,c,8,.4)
assert(dx and dy)
local edgesMoved=0
for k,v in pairs(dx) do
  assert(abs(v)<=.17 and abs(dy[k])<=.17)
  if b[k]>1 and p[k]<.45 then edgesMoved=edgesMoved+1 end
end
assert(edgesMoved>2)
-- Exercise all possible neighbours of one valid centre cell. Any
-- combination of its four corners can have a wall or an open edge.
do
  local cast=castRayStatic
  local base,powder={},{}
  for k=1,16 do base[k],powder[k]=0,.2 end
  local function bit(m,k) return math.floor(m/2^k)%2==1 end
  local function area(x,y,a,b,c)
    return (x[b]-x[a])*(y[c]-y[a])-(y[b]-y[a])*(x[c]-x[a])
  end
  for mask=0,511 do
    if bit(mask,4) then
      local cells={}
      for i=1,9 do cells[i]=bit(mask,i-1) end
      for walls=0,15 do
        castRayStatic=function(o,d,len)
          assert(d.z==0)
          return bit(walls,math.floor((o.x-1+2*(o.y-1))/.4+.5)) and .6 or len
        end
        local dx,dy=edges.round(base,powder,cells,3,.4,.6,.6)
        local x,y={},{}
        for i,k in ipairs({6,7,11,10}) do
          x[i],y[i]=.4*((k-1)%4)+(dx and dx[k] or 0),.4*math.floor((k-1)/4)+(dy and dy[k] or 0)
        end
        for j=1,4 do assert(area(x,y,j,j%4+1,(j+1)%4+1)>0,'inverted snow edge') end
      end
    end
  end
  castRayStatic=cast
end
-- The 0.8 m West Coast background grid samples a diagonal eave as
-- point-connected squares. Test both a primary ledge and an extra deck.
do
  ground=function(x,y) return abs(x-y)<.81 and 4 or 0 end
  local heights,_,cells=sample(0,0,.8,8,.35)
  for i=1,6 do
    assert(heights[i*9+i+1]==4)
    assert(not cells[i*8+i+1],'isolated high ledge')
  end
  local upper={}
  local part={verts={},uvs={},faces={},material='snow'}
  local pool={part=part,draw={},lod={{part}}}
  for i=0,8 do
    for j=0,8 do
      local k=i*9+j+1
      part.verts[k]={x=j*.8,y=i*.8,z=0}
      if i>=1 and i<=7 and abs(i-j)<=1 then upper[k]=4 end
    end
  end
  local lod=edges.finish(pool,8,.8,nil,upper,.5)
  assert(#lod[1]==1,'diagonal roof diamonds survived')
  local single={[19]=true}
  local low={}
  for i=1,81 do low[i]=0 end
  assert(edges.prune(single,8,low)==0 and single[19],'isolated ground was removed')
  local joined={[18]=true,[19]=true,[20]=true,[3]=true}
  assert(edges.prune(joined,8)==0,'bridge span or boundary was removed')
end
ground=zero
roof=function() return 4.5 end
assert(not s.contact(0,0,0))
local lower,mask,_,deck=s.probe(0,0,.5,1.2)
assert(close(lower,0) and mask==0 and close(deck,4.5))
local topH,topMask,_,extra=s.deck(0,0,lower,mask,nil,deck,.4)
assert(close(topH,4.5) and topMask==1 and not extra)
mesh.start(.45,5,85)
for i=1,8 do mesh.update(0,0,.5,{},.033,.033) end
assert(bridges>10,'missing upper layer over a fully sheltered road')
bridges=0
roof=function(x,y) if abs(x)<1.55 then return 4.5 end end
local h,m,d,top=s.farProbe(0,0,.7,12)
assert(close(h,0) and m>.1 and m<.8 and close(top,4.5))
local h2,m2=s.contact(0,0,0)
assert(close(h2,h) and close(m2,m))
local function tick(n)
  for _=1,n do mesh.update(0,0,.5,{},.033,.033) end
end
mesh.start(.45,5,85)
tick(100)
assert(bridges>10)
roof=sky
mesh.start(.45,5,85)
tick(100)
local function middle()
  for o in pairs(world) do if not o.hidden and o.z then return o.z end end
  error('missing centre')
end
local before,n=middle(),rays
local oldBuilds=builds
mesh.setDepth(1.35)
tick(1)
assert(builds-oldBuilds<=5)
tick(100)
assert(close(middle(),before*3))
assert(rays==n,'growth repeated terrain casts')
map={getMap=function()
  return {nodes={a={pos=vec3(-110,0,0),radius=4,links={b={}}},
    b={pos=vec3(110,0,0),radius=4,links={a={}}}}} end}
roads.prepare(true)
mesh.start(.65,0,75)
local _,road=s.contact(0,1.9,0)
local _,bank=s.contact(0,4.2,0)
assert(road and bank and road<.3 and bank>1)
tick(100)
assert(dirtyFaces>0)
local tree=createObject('Material')
tree:registerObject('tree')
function tree:reload() end
function tree:getId() return 23 end
tree:setField('opacityDetailMap',1,'/art/snowWeather/nature/leaf.png')
tree:setField('opacityFactor',1,'0.73')
tree:setField('detailOpacityMapStrength',1,'0.43')
snowWeather_nature={getKind=function(name) return name=='tree' and 'leaf' end,
  snowBase=function() return 1 end}
package.loaded['snowWeather/settings']={values={intensity=.8,snowfall=true}}
tick(5)
assert(tonumber(tree:getField('opacityFactor',1))>.73)
mesh.reset(true)
assert(tonumber(tree:getField('opacityFactor',1))==.73)
assert(tonumber(tree:getField('detailOpacityMapStrength',1))==.43)
assert(not next(world))
return 'PASS terrain 1.4: stems, gaps, edges, crossings, cached growth, ploughed surface, reversible tree material'
