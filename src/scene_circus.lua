-- Circus spotlight: a small arranging-under-pressure game.
-- Stage viewed from the audience; drag props while the stage is dark, then
-- make sure the right things are under the spotlight when it fires.

local draw = require 'utils/draw'
local button = require 'utils/button'

local STEP = 1 / 240

local STAGE = { x = 32, y = 86, w = 1216, h = 614 }
local PLAY = { x1 = 190, y1 = 170, x2 = 1090, y2 = 640 }
local FLOOR_Y = 606
local HUD_H = 84

-- Box2D collision categories. Invisible proscenium walls contain every
-- dynamic body; holding a non-performer temporarily disables its wall
-- collision so it can still be dragged offstage and discarded.
local CAT = {
  floor = 1,
  actor = 2,
  ball = 4,
  prop = 8,
  wall = 16,
}

local C = {
  gold = { 1.00, 0.79, 0.30 },
  egg = { 0.68, 0.80, 0.38 },
  mint = { 0.68, 1.00, 0.84 },
  white = { 0.93, 0.93, 0.93 },
  gray = { 0.60, 0.60, 0.62 },
}

local KINDS = {
  performer = { shape = 'circle', r = 24 },
  ball = { shape = 'circle', r = 28 },
  plank = { shape = 'rect', w = 132, h = 16 },
  crate = { shape = 'rect', w = 62, h = 62 },
  canister = { shape = 'rect', w = 32, h = 52 },
}

local OUTFITS = {
  { 0.82, 0.17, 0.22 },
  { 0.10, 0.54, 0.60 },
  { 0.58, 0.26, 0.66 },
  { 0.88, 0.54, 0.10 },
}

local function clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

local function setColor(c, a)
  love.graphics.setColor(c[1], c[2], c[3], a or c[4] or 1)
end

local function pointInPlay(x, y)
  return x >= PLAY.x1 and x <= PLAY.x2 and y >= PLAY.y1 and y <= PLAY.y2
end

local function boundsOf(o)
  if o.shape == 'circle' then
    return o.x - o.r, o.y - o.r, o.x + o.r, o.y + o.r
  end
  return o.x - o.w / 2, o.y - o.h / 2, o.x + o.w / 2, o.y + o.h / 2
end

local function fullyInside(o)
  local l, t, r, b = boundsOf(o)
  return l >= PLAY.x1 and t >= PLAY.y1 and r <= PLAY.x2 and b <= PLAY.y2
end

local function clampInside(o)
  local l, t, r, b = boundsOf(o)
  if l < PLAY.x1 then o.x = o.x + (PLAY.x1 - l) end
  l, t, r, b = boundsOf(o)
  if r > PLAY.x2 then o.x = o.x - (r - PLAY.x2) end
  l, t, r, b = boundsOf(o)
  if t < PLAY.y1 then o.y = o.y + (PLAY.y1 - t) end
  l, t, r, b = boundsOf(o)
  if b > PLAY.y2 then o.y = o.y - (b - PLAY.y2) end
  return o
end

-- Direct drag targets keep bodies above the floor. Performers are also kept
-- inside the play area, since they can never be removed from the stage.
local function clampDragTarget(o, x, y)
  local hw, hh
  if o.shape == 'circle' then
    hw, hh = o.r, o.r
  else
    hw, hh = o.w / 2, o.h / 2
  end
  y = math.min(y, FLOOR_Y - hh)
  if o.kind == 'performer' then
    x = clamp(x, PLAY.x1 + hw, PLAY.x2 - hw)
    y = clamp(y, PLAY.y1 + hh, FLOOR_Y - hh)
  end
  return x, y
end

local function circleHit(o, cx, cy, cr)
  if o.shape == 'circle' then
    local dx, dy = o.x - cx, o.y - cy
    return dx * dx + dy * dy <= (o.r + cr) ^ 2
  end
  local nx = clamp(cx, o.x - o.w / 2, o.x + o.w / 2)
  local ny = clamp(cy, o.y - o.h / 2, o.y + o.h / 2)
  local dx, dy = nx - cx, ny - cy
  return dx * dx + dy * dy <= cr * cr
end

local function distance(ax, ay, bx, by)
  local dx, dy = ax - bx, ay - by
  return math.sqrt(dx * dx + dy * dy)
end

return function ()
  local s = {}
  local W, H = W, H
  local font = _G['global_font']

  local resetToTitle

  local state = 'title'
  local now = 0
  local score = 0
  local eggs = 0
  local eggShake = 0
  local titleRise = 2
  local overTimer = 0

  local objects = {}
  local floats = {}
  local stagehands = {}
  local dragging = nil
  local spot = nil
  local world = nil
  local staticBodies = {}
  local spotCooldown = 0
  local stagehandTimer = 0
  local performerCount = 0

  local confirmLabel = love.graphics.newText(font(34), 'CONFIRM')
  local confirmBtn = button(draw.enclose(confirmLabel, 240, 70), function ()
    resetToTitle()
  end)
  confirmBtn.x = W / 2
  confirmBtn.y = 492
  confirmBtn.enabled = false

  ---------------------------------------------------------------------------
  -- Small helpers

  local function printCentered(str, size, x, y, color, alpha)
    local f = font(size)
    love.graphics.setFont(f)
    setColor(color, alpha)
    love.graphics.print(str, x - f:getWidth(str) / 2, y - f:getHeight() / 2)
  end

  local function dashedCircle(cx, cy, r, segments, ratio)
    segments = segments or 28
    ratio = ratio or 0.58
    for i = 0, segments - 1 do
      local a0 = (i / segments) * math.pi * 2
      local a1 = a0 + (math.pi * 2 / segments) * ratio
      love.graphics.arc('line', 'open', cx, cy, r, a0, a1, 8)
    end
  end

  local function addFloat(text, x, y, color, size)
    floats[#floats + 1] = {
      text = text, x = x, y = y, vy = -30,
      life = 1.35, max = 1.35, color = color or C.gold, size = size or 26,
    }
  end

  local function updateFloats(dt)
    for i = #floats, 1, -1 do
      local f = floats[i]
      f.life = f.life - dt
      f.y = f.y + f.vy * dt
      if f.life <= 0 then table.remove(floats, i) end
    end
  end

  ---------------------------------------------------------------------------
  -- Physics objects

  local function categoryOf(o)
    if o.kind == 'performer' then return CAT.actor end
    if o.kind == 'ball' then return CAT.ball end
    return CAT.prop
  end

  -- NOTE: love's Fixture:setMask lists categories to EXCLUDE. With no
  -- arguments a fixture collides with every category.
  local function updateFilter(o)
    if not o.fixture then return end
    o.fixture:setCategory(categoryOf(o))
    if o.kind == 'performer' then
      o.fixture:setMask()
    elseif o.held then
      -- While held, walls are disabled so the prop can be dragged offstage.
      o.fixture:setMask(CAT.wall)
    else
      o.fixture:setMask()
    end
  end

  local function makeBody(o, x, y)
    if o.body or world == nil then return end
    x, y = x or o.x, y or o.y
    o.body = love.physics.newBody(world, x, y, 'dynamic')
    local shape
    if o.shape == 'circle' then
      shape = love.physics.newCircleShape(o.r)
    else
      shape = love.physics.newRectangleShape(o.w, o.h)
    end

    local density = 0.7
    if o.kind == 'ball' then density = 0.9
    elseif o.kind == 'plank' then density = 0.4
    elseif o.kind == 'crate' then density = 0.8
    end

    o.fixture = love.physics.newFixture(o.body, shape, density)
    o.fixture:setUserData(o)
    o.body:setUserData(o)

    if o.kind == 'performer' then
      o.body:setFixedRotation(true)
      o.fixture:setFriction(0.6)
      o.fixture:setRestitution(0.05)
      o.body:setLinearDamping(0.4)
    elseif o.kind == 'ball' then
      o.body:setFixedRotation(true)
      o.body:setBullet(true)
      o.body:setSleepingAllowed(false)
      o.fixture:setFriction(0.0)
      o.fixture:setRestitution(0.65)
      o.body:setLinearDamping(0.02)
    elseif o.kind == 'plank' then
      o.fixture:setFriction(0.8)
      o.fixture:setRestitution(0.05)
      o.body:setLinearDamping(0.2)
    elseif o.kind == 'crate' then
      o.fixture:setFriction(0.7)
      o.fixture:setRestitution(0.05)
      o.body:setLinearDamping(0.2)
    elseif o.kind == 'canister' then
      o.body:setFixedRotation(true)
      o.fixture:setFriction(0.6)
      o.fixture:setRestitution(0.05)
      o.body:setLinearDamping(0.3)
    end

    updateFilter(o)
    o.x, o.y = o.body:getPosition()
    o.angle = 0
    o.body:setAwake(true)
  end

  local function syncObject(o, dt)
    if o.body == nil then return end
    o.x, o.y = o.body:getPosition()
    o.angle = o.body:getAngle()
    if o.kind == 'ball' then
      -- Keep the physical body rotation locked so a released ball cannot
      -- build angular momentum. The visible stripe still rolls to match the
      -- ball's horizontal travel, which reads as a rolling ball on screen.
      local vx = o.body:getLinearVelocity()
      if dt and dt > 0 then
        o.roll = (o.roll + vx * dt / o.r) % (math.pi * 2)
      end
      o.body:setAngularVelocity(0)
      o.body:setAngle(0)
    end
  end

  local function breakRide(p)
    local ball = p.riding
    p.riding = nil
    if ball and ball.rider == p then ball.rider = nil end
    if p.body then p.body:setGravityScale(1) end
  end

  local function newObject(kind, x, y, withBody)
    local def = KINDS[kind]
    local o = {
      kind = kind, x = x, y = y,
      shape = def.shape, r = def.r, w = def.w, h = def.h,
      held = false, collide = true, fromBubble = false, locked = false,
      roll = 0, angle = 0, gas = 0, used = false,
      tilt = 0, tiltX = 0, tiltY = 0,
      seed = love.math.random() * math.pi * 2,
    }
    if kind == 'performer' then
      performerCount = performerCount + 1
      o.outfit = OUTFITS[(performerCount - 1) % #OUTFITS + 1]
      o.state = 'awake'
      o.timer = 0
      o.riding = nil
    end
    if withBody ~= false then makeBody(o, x, y) end
    return o
  end

  local function addObject(kind, x, y, withBody)
    local o = newObject(kind, x, y, withBody)
    objects[#objects + 1] = o
    return o
  end

  local function removeObject(o)
    if o == nil then return end
    if o.riding then breakRide(o) end
    if o.kind == 'ball' then
      for i = #objects, 1, -1 do
        local p = objects[i]
        if p.riding == o then breakRide(p) end
      end
    end
    if dragging and dragging.obj == o then
      dragging = nil
    end
    if o.body then
      o.body:destroy()
      o.body = nil
      o.fixture = nil
    end
    for i = #objects, 1, -1 do
      if objects[i] == o then table.remove(objects, i) end
    end
    o.held = false
  end

  local function detachBallRiders(ball)
    for i = 1, #objects do
      local p = objects[i]
      if p.riding == ball then breakRide(p) end
    end
  end

  local function inGas(o)
    for i = 1, #objects do
      local c = objects[i]
      if c.kind == 'canister' and c.gas > 0 then
        if distance(o.x, o.y, c.x, c.y) <= 100 + (o.r or 12) then
          return true
        end
      end
    end
    return false
  end

  ---------------------------------------------------------------------------
  -- Stagehands

  local PROP_WEIGHTS = {
    { 'performer', 30 },
    { 'canister', 22 },
    { 'ball', 18 },
    { 'plank', 15 },
    { 'crate', 15 },
  }

  local function randomPropKind()
    local total = 0
    for i = 1, #PROP_WEIGHTS do total = total + PROP_WEIGHTS[i][2] end
    local r = love.math.random() * total
    for i = 1, #PROP_WEIGHTS do
      r = r - PROP_WEIGHTS[i][2]
      if r <= 0 then return PROP_WEIGHTS[i][1] end
    end
    return 'performer'
  end

  local function bubbleCenter(h)
    if h.side == 'left' then
      return 150, 360
    end
    return 1130, 360
  end

  local function spawnStagehand()
    if #stagehands >= 2 then return false end
    local free = {}
    for _, side in ipairs({ 'left', 'right' }) do
      local used = false
      for i = 1, #stagehands do
        if stagehands[i].side == side then used = true end
      end
      if not used then free[#free + 1] = side end
    end
    if #free == 0 then return false end
    local side = free[love.math.random(1, #free)]
    local kind = randomPropKind()
    local h = {
      side = side, age = 0, life = 30, prop = kind,
      carrying = false, leaving = false, leaveTimer = 0, expired = false,
      propObj = newObject(kind, 0, 0, false),
    }
    stagehands[#stagehands + 1] = h
    print(string.format('[circus] stagehand %s brings %s', side, kind))
    return true
  end

  local function takeFromBubble(h, x, y)
    if h.prop == nil or h.carrying or h.leaving then return end
    local kind = h.prop
    h.carrying = true
    local o = newObject(kind, x, y, false)
    o.fromBubble = true
    o.collide = false
    o.bubble = h
    o.held = true
    objects[#objects + 1] = o
    dragging = {
      obj = o, offX = 0, offY = 0,
      targetX = x, targetY = y,
      pointerX = x, pointerY = y,
      velX = 0, velY = 0,
      startX = x, startY = y, moved = 0, bubble = h,
    }
    print(string.format('[circus] taking %s from %s bubble', kind, h.side))
  end

  ---------------------------------------------------------------------------
  -- Spotlight

  local function spawnSpot()
    local high = love.math.random() < 0.35
    local r = high and 80 or 106
    local x = love.math.random(PLAY.x1 + r + 8, PLAY.x2 - r - 8)
    local yMax = high and 420 or PLAY.y2 - 80
    local y = love.math.random(PLAY.y1 + r + 30, yMax)
    spot = {
      phase = 'warn', t = 0,
      warn = 3.0, onDuration = 0.9, fadeDuration = 0.4,
      x = x, y = y, r = r, high = high,
    }
    print(string.format('[circus] spot %s at %d,%d r=%d',
      high and 'HIGH' or 'normal', x, y, r))
  end

  local function triggerGameOver()
    if state ~= 'playing' then return end
    state = 'over'
    overTimer = 0
    dragging = nil
    for i = 1, #objects do objects[i].held = false end
    confirmBtn.enabled = false
    print(string.format('[circus] GAME OVER score=%d', score))
  end

  local function addEgg(x, y)
    if state ~= 'playing' then return end
    eggs = math.min(5, eggs + 1)
    eggShake = 1
    addFloat('EGG +1', x, y, C.egg, 24)
    print(string.format('[circus] rotten egg (%d/5)', eggs))
    if eggs >= 5 then triggerGameOver() end
  end

  local function resolveSpot()
    local debris = {}
    local gained = 0
    for i = 1, #objects do
      local o = objects[i]
      if o.collide and circleHit(o, spot.x, spot.y, spot.r) then
        if o.kind == 'performer' then
          if o.state == 'awake' then
            if o.held then
              -- A grabbed performer is still being arranged, not performing.
              addFloat('RELEASE TO SCORE', o.x, o.y - 52, C.gray, 18)
            else
              local mult = 1
              if spot.high then mult = mult * 2 end
              if o.riding then mult = mult * 2 end
              if inGas(o) then mult = mult * 2 end
              score = score + mult
              gained = gained + mult
              addFloat('+' .. mult, o.x, o.y - 52, C.gold, mult > 2 and 32 or 28)
              o.state = 'sleep'
              o.timer = 0
              print(string.format('[circus] performer scores %d (high=%s ball=%s gas=%s)',
                mult, tostring(spot.high), tostring(o.riding ~= nil), tostring(inGas(o))))
            end
          elseif o.state == 'sleep' then
            -- Sleeping performers count as clutter even while dragged.
            debris[#debris + 1] = o
          end
        elseif o.kind == 'canister' then
          -- Canisters count as clutter even while dragged.
          debris[#debris + 1] = o
        end
      end
    end
    for i = 1, #debris do
      if state ~= 'playing' then break end
      addEgg(debris[i].x, debris[i].y - 46 - (i - 1) * 32)
    end
    print(string.format('[circus] spot resolved: +%d score, eggs=%d, debris=%d',
      gained, eggs, #debris))
  end

  local function updateSpot(dt)
    if spot == nil then
      spotCooldown = spotCooldown - dt
      if spotCooldown <= 0 then spawnSpot() end
      return
    end
    spot.t = spot.t + dt
    if spot.phase == 'warn' and spot.t >= spot.warn then
      spot.phase = 'on'
      spot.t = 0
      resolveSpot()
    elseif spot.phase == 'on' and spot.t >= spot.onDuration then
      spot.phase = 'fade'
      spot.t = 0
    elseif spot.phase == 'fade' and spot.t >= spot.fadeDuration then
      spot = nil
      spotCooldown = 2.4 + love.math.random() * 2.2
    end
  end

  ---------------------------------------------------------------------------
  -- Game lifecycle

  local function clearObjects()
    dragging = nil
    for i = 1, #objects do
      local o = objects[i]
      if o.body then
        o.body:destroy()
        o.body = nil
        o.fixture = nil
      end
    end
    objects = {}
  end

  resetToTitle = function ()
    clearObjects()
    state = 'title'
    spot = nil
    stagehands = {}
    floats = {}
    score = 0
    eggs = 0
    eggShake = 0
    titleRise = 2
    overTimer = 0
    confirmBtn.enabled = false
  end

  local function startGame()
    clearObjects()
    state = 'playing'
    score = 0
    eggs = 0
    eggShake = 0
    overTimer = 0
    titleRise = 0
    spot = nil
    stagehands = {}
    floats = {}
    performerCount = 0
    spotCooldown = 3.2
    stagehandTimer = 6.5

    addObject('crate', 300, FLOOR_Y - 31)
    addObject('performer', 430, FLOOR_Y - 24)
    addObject('ball', 640, FLOOR_Y - 28)
    addObject('performer', 760, FLOOR_Y - 24)
    addObject('plank', 900, FLOOR_Y - 8)
    addObject('canister', 1050, FLOOR_Y - 26)
    print('[circus] game start')
  end

  local function activateCanister(o)
    if o.used or o.body == nil then return end
    o.used = true
    o.locked = true
    o.gas = 5
    addFloat('AIR!', o.x, o.y - 52, C.mint, 26)
    print('[circus] canister activated')
  end

  -- A released ball keeps its collision volume but not the drag's throw.
  -- It is left at rest, with no linear or angular momentum. Its visual roll is
  -- retained so the stripe does not snap back when the mouse is let go.
  local function settleBall(o)
    if not o.body then return end
    o.body:setLinearVelocity(0, 0)
    o.body:setAngularVelocity(0)
    o.body:setAngle(0)
    o.body:setAwake(true)
  end

  local function beginDrag(o, x, y)
    if o.body == nil then return end
    if o.riding then breakRide(o) end
    if o.kind == 'ball' then detachBallRiders(o) end
    o.held = true
    updateFilter(o)
    o.body:setAwake(true)
    o.tilt = 0
    local bx, by = o.body:getPosition()
    dragging = {
      obj = o,
      offX = bx - x, offY = by - y,
      targetX = bx, targetY = by,
      pointerX = x, pointerY = y,
      velX = 0, velY = 0,
      startX = x, startY = y, moved = 0, bubble = o.bubble,
    }
  end

  local function finishDrag(x, y)
    if dragging == nil then return end
    local ob = dragging.obj
    local bub = dragging.bubble
    local moved = dragging.moved
    local tx, ty = dragging.targetX, dragging.targetY

    dragging = nil
    ob.held = false
    if ob.body then
      ob.body:setPosition(tx, ty)
      syncObject(ob)
      ob.body:setAwake(true)
    end

    -- A click (not a drag) on a placed canister fires it.
    if ob.kind == 'canister' and not ob.used and ob.body
      and not ob.fromBubble and moved < 6 then
      activateCanister(ob)
      return
    end

    if ob.fromBubble then
      if ob.body and (fullyInside(ob) or pointInPlay(ob.x, ob.y)) then
        clampInside(ob)
        ob.body:setPosition(ob.x, ob.y)
        ob.body:setLinearVelocity(0, 0)
        ob.collide = true
        ob.fromBubble = false
        ob.bubble = nil
        updateFilter(ob)
        if ob.kind == 'ball' then settleBall(ob) end
        if bub then
          bub.prop = nil
          bub.carrying = false
          bub.leaving = true
          bub.leaveTimer = 0.6
        end
        print('[circus] prop placed: ' .. ob.kind)
      else
        removeObject(ob)
        if bub then
          bub.carrying = false
          if bub.expired then
            bub.leaving = true
            bub.leaveTimer = 0.6
          end
        end
      end
      return
    end

    if ob.kind == 'performer' then
      -- Performers are permanent stage occupants: never discard them. The
      -- walls should make this impossible, but clamp as a safety net.
      if not pointInPlay(ob.x, ob.y) then
        clampInside(ob)
        ob.body:setPosition(ob.x, ob.y)
      end
      ob.body:setLinearVelocity(0, 0)
      ob.body:setAngularVelocity(0)
    elseif ob.kind == 'ball' then
      if not pointInPlay(ob.x, ob.y) then
        print('[circus] discarded: ball')
        removeObject(ob)
        return
      end
      updateFilter(ob)
      settleBall(ob)
    elseif ob.kind == 'canister' and ob.used then
      -- A fired canister may be repositioned but never taken off stage.
      updateFilter(ob)
      if not pointInPlay(ob.x, ob.y) then
        clampInside(ob)
        ob.body:setPosition(ob.x, ob.y)
      end
      ob.body:setLinearVelocity(0, 0)
      ob.body:setAngularVelocity(0)
    else
      updateFilter(ob)
      if not pointInPlay(ob.x, ob.y) then
        print('[circus] discarded: ' .. ob.kind)
        removeObject(ob)
        return
      end
      ob.body:setLinearVelocity(0, 0)
      ob.body:setAngularVelocity(0)
    end
  end

  -- A performer is "on" a ball when its centre is above the ball, within the
  -- 60 degree cone of vertical, and close enough to the ball's top.
  local function canMount(p, ball)
    if p.kind ~= 'performer' or ball.kind ~= 'ball' then return false end
    if p.body == nil or ball.body == nil then return false end
    if p.riding or ball.rider then return false end
    local dx, dy = p.x - ball.x, p.y - ball.y
    if dy >= 0 then return false end
    local dist = math.sqrt(dx * dx + dy * dy)
    local angle = math.deg(math.atan2(math.abs(dx), -dy))
    return angle < 60 and dist <= ball.r + 24 + 10
  end

  local function knockPerformer(p, ball)
    if p.state ~= 'awake' then return end
    if p.riding then breakRide(p) end
    p.state = 'dizzy'
    p.timer = 0
    addFloat('DIZZY!', p.x, p.y - 66, C.egg, 24)
    addEgg(p.x, p.y - 38)
    print(string.format('[circus] ball knocks performer, eggs=%d', eggs))
  end

  local function updatePerformers(dt)
    for i = 1, #objects do
      local o = objects[i]
      if o.kind == 'performer' and (o.state == 'sleep' or o.state == 'dizzy') then
        o.timer = o.timer + dt
        if o.timer >= 15 then
          o.state = 'awake'
          o.timer = 0
        end
      end
    end
  end

  local function updateCanisters(dt)
    for i = 1, #objects do
      local o = objects[i]
      if o.kind == 'canister' and o.gas > 0 then
        o.gas = math.max(0, o.gas - dt)
      end
    end
  end

  ---------------------------------------------------------------------------
  -- Box2D world and contacts

  local function pairOf(fa, fb)
    local a = fa:getUserData()
    local b = fb:getUserData()
    if a == nil or b == nil then return nil end
    if a.kind == 'ball' and b.kind == 'performer' then return a, b end
    if b.kind == 'ball' and a.kind == 'performer' then return b, a end
    return nil
  end

  local function beginContact(fa, fb, contact)
    if state ~= 'playing' then return end
    local ball, actor = pairOf(fa, fb)
    if ball == nil or actor == nil then return end
    -- The ball a performer is riding must never knock its own rider.
    if actor.riding == ball then return end
    if actor.state ~= 'awake' then return end
    -- A held ball cannot mount anyone, so it stays solid and can still knock.
    if not ball.held and canMount(actor, ball) then return end
    local vx, vy = ball.body:getLinearVelocity()
    if ball.held and dragging and dragging.obj == ball then
      -- Direct drag snaps the body to its target, so the contact may be
      -- reported on the following step when the body velocity is already 0.
      -- Use the drag's smoothed velocity to preserve the knock rule.
      vx, vy = dragging.velX, dragging.velY
    end
    if vx * vx + vy * vy < 25 * 25 then return end
    knockPerformer(actor, ball)
  end

  local function preSolve(fa, fb, contact)
    if state ~= 'playing' then return end
    local ball, actor = pairOf(fa, fb)
    if ball == nil or actor == nil then return end
    -- The rider is held in place every step, so its contact with the ball
    -- must stay disabled for as long as the ride lasts.
    if actor.riding == ball then
      contact:setEnabled(false)
      return
    end
    -- A grabbed body still keeps its collision volume. Only a pair that is
    -- about to be mounted has its contact suppressed, so the performer can
    -- settle on top without the ball bouncing away. This also applies while
    -- the performer is being positioned, otherwise holding it against the
    -- ball would shove the ball out from under the drop point.
    if actor.state ~= 'awake' or actor.riding then return end
    if not ball.held and canMount(actor, ball) then
      contact:setEnabled(false)
    end
  end

  -- A dragged body is effectively moved by the mouse, so a contact can give
  -- the other body an enormous impulse. Cap the pushed body's speed so props
  -- and performers get nudged aside instead of launched across the stage.
  local PUSH_MAX_SPEED = 160

  local function postSolve(fa, fb, contact, normalImpulse, tangentImpulse)
    if state ~= 'playing' or dragging == nil or dragging.obj.body == nil then
      return
    end
    local held = dragging.obj.body
    local a, b = fa:getBody(), fb:getBody()
    local other
    if a == held then
      other = b
    elseif b == held then
      other = a
    end
    if other == nil or other:getType() ~= 'dynamic' then return end
    local vx, vy = other:getLinearVelocity()
    local speed = math.sqrt(vx * vx + vy * vy)
    if speed > PUSH_MAX_SPEED then
      other:setLinearVelocity(vx / speed * PUSH_MAX_SPEED,
        vy / speed * PUSH_MAX_SPEED)
    end
    local av = other:getAngularVelocity()
    if math.abs(av) > 4 then
      other:setAngularVelocity(av > 0 and 4 or -4)
    end
  end

  love.physics.setMeter(64)
  world = love.physics.newWorld(0, 9.81 * 64, true)
  world:setCallbacks(beginContact, nil, preSolve, postSolve)

  local function staticBox(cx, cy, w, h, cat, mask)
    local body = love.physics.newBody(world, cx, cy, 'static')
    local shape = love.physics.newRectangleShape(w, h)
    local fixture = love.physics.newFixture(body, shape)
    fixture:setCategory(cat)
    fixture:setMask(unpack(mask))
    fixture:setFriction(0.7)
    fixture:setRestitution(0.1)
    staticBodies[#staticBodies + 1] = body
    return body, fixture
  end

  -- A floor across the whole visible stage.
  staticBox(W / 2, FLOOR_Y + 20, W + 400, 40, CAT.floor, {})
  -- Invisible proscenium walls. They contain every dynamic body while it is
  -- not held; holding a non-performer disables its wall collision so that it
  -- can deliberately be dragged offstage and discarded.
  local wallExclude = { CAT.floor }
  local wallH = FLOOR_Y - PLAY.y1 + 40
  staticBox(PLAY.x1 - 10, (PLAY.y1 + FLOOR_Y) / 2, 20, wallH, CAT.wall, wallExclude)
  staticBox(PLAY.x2 + 10, (PLAY.y1 + FLOOR_Y) / 2, 20, wallH, CAT.wall, wallExclude)
  staticBox((PLAY.x1 + PLAY.x2) / 2, PLAY.y1 - 10, PLAY.x2 - PLAY.x1, 20,
    CAT.wall, wallExclude)

  local function updateRiders()
    -- Keep an existing rider seated on top of the ball by tracking the ball
    -- directly. A weld joint between two fixed-rotation bodies is unstable
    -- (the joint's angular constraint has no inertia to work with), which made
    -- the ball shoot away as soon as a performer mounted it.
    for i = 1, #objects do
      local p = objects[i]
      if p.kind == 'performer' and p.riding then
        local b = p.riding
        if b.body == nil or p.body == nil or b.held or p.held then
          breakRide(p)
        else
          local bx, by = b.body:getPosition()
          local vx, vy = b.body:getLinearVelocity()
          p.body:setGravityScale(0)
          p.body:setPosition(bx, by - b.r - 24)
          p.body:setLinearVelocity(vx, vy)
          p.body:setAngularVelocity(0)
          p.body:setAngle(0)
          p.body:setAwake(true)
          p.x, p.y = p.body:getPosition()
        end
      end
    end

    for i = 1, #objects do
      local b = objects[i]
      if b.kind == 'ball' and b.body and not b.held and b.rider == nil then
        for j = 1, #objects do
          local p = objects[j]
          if p.kind == 'performer' and p.state == 'awake' and p.body
            and not p.held and p.riding == nil and canMount(p, b) then
            local bx, by = b.body:getPosition()
            local vx, vy = b.body:getLinearVelocity()
            p.riding = b
            b.rider = p
            p.body:setGravityScale(0)
            p.body:setPosition(bx, by - b.r - 24)
            p.body:setLinearVelocity(vx, vy)
            p.body:setAngularVelocity(0)
            p.body:setAngle(0)
            p.body:setAwake(true)
            p.x, p.y = p.body:getPosition()
            addFloat('BALL x2', bx, by - b.r - 60, C.mint, 22)
            break
          end
        end
      end
    end
  end

  local DRAG_MAX_SPEED = 6000

  local function applyDrag(dt)
    if dragging == nil or dragging.obj.body == nil then return end
    local o = dragging.obj
    local bx, by = o.body:getPosition()
    local vx = (dragging.targetX - bx) / dt
    local vy = (dragging.targetY - by) / dt
    local len = math.sqrt(vx * vx + vy * vy)
    if len > DRAG_MAX_SPEED then
      vx, vy = vx / len * DRAG_MAX_SPEED, vy / len * DRAG_MAX_SPEED
    end
    -- Smoothed drag velocity drives the suspended lean. Deriving it from the
    -- actual per-step movement keeps it stable even when mouse events arrive
    -- less often than physics steps.
    local smooth = math.min(1, dt * 18)
    dragging.velX = dragging.velX + (vx - dragging.velX) * smooth
    dragging.velY = dragging.velY + (vy - dragging.velY) * smooth
    o.body:setLinearVelocity(vx, vy)
    o.body:setAngularVelocity(0)
    o.body:setAngle(0)
    o.body:setAwake(true)
  end

  -- The held body is authoritative: even if a contact pushes it during the
  -- physics step, it is snapped back to the mouse target afterwards.
  local function snapDraggedBody()
    if dragging == nil or dragging.obj.body == nil then return end
    local o = dragging.obj
    o.body:setPosition(dragging.targetX, dragging.targetY)
    o.body:setLinearVelocity(0, 0)
    o.body:setAngularVelocity(0)
    o.body:setAngle(0)
    o.x, o.y = dragging.targetX, dragging.targetY
    o.angle = 0
  end

  -- A held object leans opposite to the cursor movement, pivoting around the
  -- point where it was grabbed, which reads as hanging from the mouse.
  local function updateDragTilt(dt)
    for i = 1, #objects do
      local o = objects[i]
      local target = 0
      if dragging and dragging.obj == o and o.kind ~= 'ball' then
        local lean = dragging.offY < 0 and -1 or 1
        target = clamp(lean * dragging.velX * 0.00012, -0.16, 0.16)
        o.tiltX = dragging.pointerX
        o.tiltY = dragging.pointerY
      end
      local k = math.min(1, dt * 12)
      o.tilt = o.tilt + (target - o.tilt) * k
      if math.abs(o.tilt) < 0.0005 then o.tilt = 0 end
    end
  end

  local function updatePhysics(dt)
    applyDrag(dt)
    world:update(dt)
    for i = 1, #objects do syncObject(objects[i], dt) end
    snapDraggedBody()
    -- Safety net: a performer can never end up outside the play area.
    for i = 1, #objects do
      local o = objects[i]
      if o.kind == 'performer' and o.body and not pointInPlay(o.x, o.y) then
        clampInside(o)
        o.body:setPosition(o.x, o.y)
        o.body:setLinearVelocity(0, 0)
      end
    end
    if state ~= 'playing' then return end
    updateRiders()
  end

  local function updateStagehands(dt)
    for i = #stagehands, 1, -1 do
      local h = stagehands[i]
      h.age = h.age + dt
      if h.leaving then
        h.leaveTimer = h.leaveTimer - dt
        if h.leaveTimer <= 0 then table.remove(stagehands, i) end
      elseif h.age >= h.life then
        if h.carrying then
          h.expired = true
        else
          h.leaving = true
          h.leaveTimer = 0.6
          print('[circus] stagehand ' .. h.side .. ' leaves')
        end
      end
    end

    stagehandTimer = stagehandTimer - dt
    if stagehandTimer <= 0 then
      if spawnStagehand() then
        stagehandTimer = 20 + love.math.random() * 8
      else
        stagehandTimer = 2.5
      end
    end
  end

  local function updatePlaying(dt)
    if titleRise < 1.2 then titleRise = titleRise + dt end
    updateCanisters(dt)
    updatePerformers(dt)
    updatePhysics(dt)
    if state ~= 'playing' then return end
    updateStagehands(dt)
    updateSpot(dt)
  end

  ---------------------------------------------------------------------------
  -- Drawing

  local function dashedRect(x, y, w, h, dash, gap)
    dash = dash or 14
    gap = gap or 10
    for px = x, x + w - dash, dash + gap do
      love.graphics.line(px, y, math.min(px + dash, x + w), y)
      love.graphics.line(px, y + h, math.min(px + dash, x + w), y + h)
    end
    for py = y, y + h - dash, dash + gap do
      love.graphics.line(x, py, x, math.min(py + dash, y + h))
      love.graphics.line(x + w, py, x + w, math.min(py + dash, y + h))
    end
  end

  local function drawBackground()
    love.graphics.clear(0.045, 0.045, 0.05)
    love.graphics.setColor(0.09, 0.09, 0.10, 1)
    love.graphics.rectangle('fill', STAGE.x, STAGE.y, STAGE.w, STAGE.h)
    love.graphics.setColor(0.13, 0.13, 0.14, 1)
    love.graphics.rectangle('fill', PLAY.x1, PLAY.y1, PLAY.x2 - PLAY.x1, PLAY.y2 - PLAY.y1)
    love.graphics.setColor(0.26, 0.26, 0.28, 1)
    love.graphics.rectangle('fill', STAGE.x, FLOOR_Y, STAGE.w, 2)
    love.graphics.setColor(0.50, 0.50, 0.52, 1)
    love.graphics.rectangle('fill', PLAY.x1, FLOOR_Y, PLAY.x2 - PLAY.x1, 2)
    love.graphics.setColor(0.62, 0.62, 0.64, 1)
    love.graphics.setLineWidth(2)
    love.graphics.rectangle('line', STAGE.x, STAGE.y, STAGE.w, STAGE.h)
    love.graphics.setColor(0.60, 0.60, 0.62, 0.22)
    love.graphics.setLineWidth(1)
    dashedRect(PLAY.x1, PLAY.y1, PLAY.x2 - PLAY.x1, PLAY.y2 - PLAY.y1)
  end

  local function drawPerformer(o)
    local x, y = o.x, o.y
    local outfit = o.outfit

    if o.state == 'sleep' then
      love.graphics.setColor(outfit[1], outfit[2], outfit[3], 0.55)
      love.graphics.rectangle('fill', x - 26, y + 8, 48, 18, 9)
      love.graphics.setColor(0.93, 0.93, 0.93, 1)
      love.graphics.circle('fill', x - 34, y + 16, 9)
      love.graphics.setColor(0.85, 0.85, 0.90, 0.9)
      love.graphics.setFont(font(18))
      love.graphics.print('z z', x + 8, y - 18)
      return
    end

    local wob = 0
    if o.state == 'dizzy' then
      wob = math.sin(now * 12 + o.seed) * 4
    end
    local px = x + wob

    love.graphics.setColor(0.80, 0.80, 0.82, 1)
    love.graphics.setLineWidth(3)
    love.graphics.line(px - 6, y + 10, px - 8, y + 27)
    love.graphics.line(px + 6, y + 10, px + 8, y + 27)

    love.graphics.setColor(outfit[1], outfit[2], outfit[3], 1)
    love.graphics.polygon('fill', px - 15, y + 15, px, y - 12, px + 15, y + 15)

    love.graphics.setLineWidth(3)
    love.graphics.line(px - 12, y - 4, px - 23, y + 7)
    love.graphics.line(px + 12, y - 4, px + 23, y + 7)

    love.graphics.setColor(0.94, 0.94, 0.94, 1)
    love.graphics.circle('fill', px, y - 25, 11)
    love.graphics.setColor(0.05, 0.05, 0.05, 1)
    love.graphics.circle('fill', px - 4, y - 26, 1.7)
    love.graphics.circle('fill', px + 4, y - 26, 1.7)

    love.graphics.setColor(outfit[1] * 0.75, outfit[2] * 0.75, outfit[3] * 0.75, 1)
    love.graphics.rectangle('fill', px - 9, y - 43, 18, 8, 2)

    if o.state == 'dizzy' then
      love.graphics.setColor(1, 0.85, 0.3, 1)
      for i = 1, 3 do
        local a = now * 4 + i * 2.09
        love.graphics.circle('fill',
          px + math.cos(a) * 19, y - 42 + math.sin(a) * 4, 2.5)
      end
    end
  end

  local function drawBall(o)
    local x, y, r = o.x, o.y, o.r
    love.graphics.setColor(0.92, 0.92, 0.92, 1)
    love.graphics.circle('fill', x, y, r)
    love.graphics.setColor(0.74, 0.18, 0.18, 1)
    love.graphics.setLineWidth(3)
    love.graphics.push()
    love.graphics.translate(x, y)
    love.graphics.rotate(o.roll)
    love.graphics.line(-r * 0.8, 0, r * 0.8, 0)
    love.graphics.circle('fill', r * 0.45, 0, 3.5)
    love.graphics.pop()
    love.graphics.setColor(0.10, 0.10, 0.10, 1)
    love.graphics.setLineWidth(2)
    love.graphics.circle('line', x, y, r)
  end

  local function drawPlank(o)
    local w, h = o.w, o.h
    love.graphics.push()
    love.graphics.translate(o.x, o.y)
    love.graphics.rotate(o.angle or 0)
    love.graphics.setColor(0.55, 0.35, 0.20, 1)
    love.graphics.rectangle('fill', -w / 2, -h / 2, w, h, 2)
    love.graphics.setColor(0.15, 0.10, 0.06, 1)
    love.graphics.setLineWidth(2)
    love.graphics.rectangle('line', -w / 2, -h / 2, w, h, 2)
    love.graphics.setColor(0.76, 0.53, 0.29, 1)
    love.graphics.line(-w / 2 + 8, 0, w / 2 - 8, 0)
    love.graphics.pop()
  end

  local function drawCrate(o)
    local w, h = o.w, o.h
    love.graphics.push()
    love.graphics.translate(o.x, o.y)
    love.graphics.rotate(o.angle or 0)
    love.graphics.setColor(0.50, 0.30, 0.16, 1)
    love.graphics.rectangle('fill', -w / 2, -h / 2, w, h, 3)
    love.graphics.setColor(0.15, 0.10, 0.06, 1)
    love.graphics.setLineWidth(2)
    love.graphics.rectangle('line', -w / 2, -h / 2, w, h, 3)
    love.graphics.setColor(0.68, 0.45, 0.24, 1)
    love.graphics.line(-w / 2 + 6, -h / 2 + 6, w / 2 - 6, h / 2 - 6)
    love.graphics.line(w / 2 - 6, -h / 2 + 6, -w / 2 + 6, h / 2 - 6)
    love.graphics.pop()
  end

  local function drawCanister(o)
    local x, y, w, h = o.x, o.y, o.w, o.h
    love.graphics.setColor(o.used and 0.32 or 0.66,
      o.used and 0.32 or 0.67, o.used and 0.34 or 0.69, 1)
    love.graphics.rectangle('fill', x - w / 2, y - h / 2, w, h, 4)
    love.graphics.setColor(0.15, 0.15, 0.16, 1)
    love.graphics.setLineWidth(2)
    love.graphics.rectangle('line', x - w / 2, y - h / 2, w, h, 4)
    love.graphics.setColor(o.used and 0.25 or 0.80, o.used and 0.25 or 0.22,
      o.used and 0.27 or 0.20, 1)
    love.graphics.rectangle('fill', x - w / 2 + 2, y - h / 2 + 5, w - 4, 8)
    love.graphics.setColor(0.15, 0.15, 0.16, 1)
    love.graphics.rectangle('fill', x + w / 2 - 2, y - h / 2 + 1, 8, 6, 2)
    love.graphics.circle('fill', x, y - h / 2 - 2, 4)
    love.graphics.setFont(font(14))
    love.graphics.setColor(0.08, 0.08, 0.08, 1)
    love.graphics.print(o.used and 'X' or 'AIR', x - (o.used and 4 or 12), y + 2)
    if o.used then
      love.graphics.setColor(0.10, 0.10, 0.10, 1)
      love.graphics.rectangle('fill', x - 7, y + h / 2 - 9, 14, 7, 1)
    end
  end

  local function drawGasFront()
    for i = 1, #objects do
      local o = objects[i]
      if o.kind == 'canister' and o.gas > 0 then
        local t = now
        for k = 1, 7 do
          local a = k / 7 * math.pi * 2 + t * 0.7
          local dist = 48 + 18 * math.sin(t * 2.2 + k)
          love.graphics.setColor(0.68, 1, 0.84, 0.13)
          love.graphics.circle('fill',
            o.x + math.cos(a) * dist, o.y + math.sin(a) * dist * 0.62, 18)
        end
        love.graphics.setColor(0.68, 1, 0.84, 0.35)
        love.graphics.setLineWidth(1)
        love.graphics.circle('line', o.x, o.y, 100)
      end
    end
  end

  local function drawObjectRaw(o)
    if o.kind == 'performer' then
      drawPerformer(o)
    elseif o.kind == 'ball' then
      drawBall(o)
    elseif o.kind == 'plank' then
      drawPlank(o)
    elseif o.kind == 'crate' then
      drawCrate(o)
    elseif o.kind == 'canister' then
      drawCanister(o)
    end
  end

  local function pushTilt(o)
    if o.kind == 'ball' or math.abs(o.tilt or 0) < 0.0005 then return false end
    love.graphics.push()
    love.graphics.translate(o.tiltX, o.tiltY)
    love.graphics.rotate(o.tilt)
    love.graphics.translate(-o.tiltX, -o.tiltY)
    return true
  end

  local function drawObject(o, force)
    if o.held and not force then return end
    local tilted = pushTilt(o)
    drawObjectRaw(o)
    if tilted then love.graphics.pop() end
  end

  local function drawObjects()
    for i = 1, #objects do
      local o = objects[i]
      if o.kind ~= 'performer' then drawObject(o) end
    end
    local performers = {}
    for i = 1, #objects do
      if objects[i].kind == 'performer' then
        performers[#performers + 1] = objects[i]
      end
    end
    table.sort(performers, function (a, b) return a.y < b.y end)
    for i = 1, #performers do drawObject(performers[i]) end

    drawGasFront()

    if dragging then
      local o = dragging.obj
      if o then
        local tilted = pushTilt(o)
        drawObjectRaw(o)
        local inside = fullyInside(o)
        love.graphics.setColor(inside and 0.55 or 0.95, inside and 1 or 0.32,
          inside and 0.65 or 0.28, 1)
        love.graphics.setLineWidth(2)
        if o.shape == 'circle' then
          love.graphics.circle('line', o.x, o.y, o.r + 8)
        else
          love.graphics.rectangle('line', o.x - o.w / 2 - 7, o.y - o.h / 2 - 7,
            o.w + 14, o.h + 14, 4)
        end
        if tilted then love.graphics.pop() end
      end
    end
  end

  ---------------------------------------------------------------------------
  -- Spotlight

  local function drawSpot()
    if spot == nil then return end
    local high = spot.high
    local light = high and { 1.0, 0.78, 0.25 } or { 1.0, 0.94, 0.62 }
    local x, y, r = spot.x, spot.y, spot.r

    if spot.phase == 'warn' then
      love.graphics.setColor(light[1], light[2], light[3], 0.06)
      love.graphics.polygon('fill', x - 22, STAGE.y, x + 22, STAGE.y, x + r, y, x - r, y)

      love.graphics.setColor(light[1], light[2], light[3], 0.9)
      love.graphics.setLineWidth(2)
      dashedCircle(x, y, r, 30, 0.55)
      if high then
        love.graphics.setColor(light[1], light[2], light[3], 0.5)
        dashedCircle(x, y, r + 13, 16, 0.5)
      end

      love.graphics.setColor(light[1], light[2], light[3], 0.95)
      love.graphics.setLineWidth(2)
      love.graphics.line(x - 13, y, x + 13, y)
      love.graphics.line(x, y - 13, x, y + 13)
      love.graphics.circle('line', x, y, 7)

      local remain = math.max(0, spot.warn - spot.t)
      printCentered(string.format('%.1f', remain), 34, x, y - r - 34, light)
      printCentered('SPOTLIGHT', 16, x, y - r - 62, light, 0.75)
      if high then
        printCentered('HIGH x2', 22, x, y + r + 28, light)
      end
    else
      local a
      if spot.phase == 'on' then
        a = math.min(1, spot.t / 0.10) * math.min(1, (spot.onDuration - spot.t) / 0.16)
      else
        a = math.max(0, 1 - spot.t / spot.fadeDuration)
      end
      love.graphics.setColor(light[1], light[2], light[3], 0.08 * a)
      love.graphics.polygon('fill', x - 22, STAGE.y, x + 22, STAGE.y, x + r, y, x - r, y)
      love.graphics.setBlendMode('add')
      love.graphics.setColor(light[1], light[2], light[3], 0.20 * a)
      love.graphics.circle('fill', x, y, r)
      love.graphics.setColor(1, 0.98, 0.85, 0.10 * a)
      love.graphics.circle('fill', x, y, r * 0.6)
      love.graphics.setBlendMode('alpha')
      love.graphics.setColor(light[1], light[2], light[3], 0.95 * a)
      love.graphics.setLineWidth(3)
      love.graphics.circle('line', x, y, r)
      if high then
        love.graphics.setColor(light[1], light[2], light[3], 0.6 * a)
        love.graphics.setLineWidth(2)
        love.graphics.circle('line', x, y, r + 14)
      end
    end
  end

  ---------------------------------------------------------------------------
  -- Stagehands

  local function drawStagehand(h)
    local side = h.side
    local baseX = side == 'left' and 88 or 1192
    local outDir = side == 'left' and -1 or 1
    local leaveP = h.leaving and (1 - h.leaveTimer / 0.6) or 0
    local x = baseX + outDir * leaveP * 110
    local y = 606

    love.graphics.setColor(0.75, 0.75, 0.77, 1)
    love.graphics.setLineWidth(6)
    love.graphics.line(x - 8, y - 48, x - 9, y - 4)
    love.graphics.line(x + 8, y - 48, x + 9, y - 4)
    love.graphics.setColor(0.30, 0.30, 0.32, 1)
    love.graphics.rectangle('fill', x - 17, y - 105, 34, 60, 4)
    love.graphics.setColor(0.93, 0.93, 0.93, 1)
    love.graphics.circle('fill', x, y - 120, 13)
    love.graphics.setColor(0.10, 0.10, 0.10, 1)
    love.graphics.circle('fill', x + (side == 'left' and 4 or -4), y - 121, 1.8)

    local inward = side == 'left' and 1 or -1
    love.graphics.setColor(0.30, 0.30, 0.32, 1)
    love.graphics.setLineWidth(5)
    love.graphics.line(x + inward * 12, y - 96, x + inward * 30, y - 135)

    local bx, by = bubbleCenter(h)
    bx = bx + outDir * leaveP * 110
    local bw, bh = 150, 130
    local tailX = x + inward * 30

    love.graphics.setColor(0.93, 0.93, 0.93, 1)
    love.graphics.polygon('fill', bx - 12, by + 58, bx + 12, by + 58, tailX, by + 92)
    love.graphics.setColor(0.93, 0.93, 0.93, 1)
    love.graphics.rectangle('fill', bx - bw / 2, by - bh / 2, bw, bh, 10)
    love.graphics.setColor(0.08, 0.08, 0.08, 1)
    love.graphics.setLineWidth(2)
    love.graphics.rectangle('line', bx - bw / 2, by - bh / 2, bw, bh, 10)

    love.graphics.setFont(font(15))
    love.graphics.setColor(0.20, 0.20, 0.22, 1)
    local remain = math.max(0, math.ceil(h.life - h.age))
    love.graphics.print(string.format('%ds', remain), bx - 10, by - bh / 2 + 7)

    if h.prop and not h.carrying then
      love.graphics.push()
      love.graphics.translate(bx, by + 10)
      love.graphics.scale(0.62)
      local preview = h.propObj
      preview.x, preview.y = 0, 0
      if preview.kind == 'performer' then
        drawPerformer(preview)
      elseif preview.kind == 'ball' then
        drawBall(preview)
      elseif preview.kind == 'plank' then
        drawPlank(preview)
      elseif preview.kind == 'crate' then
        drawCrate(preview)
      elseif preview.kind == 'canister' then
        drawCanister(preview)
      end
      love.graphics.pop()
      love.graphics.setFont(font(13))
      love.graphics.setColor(0.20, 0.20, 0.22, 1)
      love.graphics.print('DRAG', bx - 17, by + 43)
    else
      love.graphics.setColor(0.20, 0.20, 0.22, 1)
      love.graphics.setFont(font(22))
      love.graphics.print('...', bx - 11, by - 8)
    end
  end

  ---------------------------------------------------------------------------
  -- UI

  local function drawEggIcon(x, y, filled, scale)
    scale = scale or 1
    local rx, ry = 8 * scale, 11 * scale
    if filled then
      love.graphics.setColor(0.72, 0.82, 0.42, 1)
      love.graphics.ellipse('fill', x, y, rx, ry)
      love.graphics.setColor(0.10, 0.10, 0.10, 1)
      love.graphics.setLineWidth(1)
      love.graphics.ellipse('line', x, y, rx, ry)
    else
      love.graphics.setColor(0.42, 0.42, 0.44, 0.9)
      love.graphics.setLineWidth(2)
      love.graphics.ellipse('line', x, y, rx, ry)
    end
  end

  local function drawHUD()
    love.graphics.setColor(0.045, 0.045, 0.05, 1)
    love.graphics.rectangle('fill', 0, 0, W, HUD_H)
    love.graphics.setColor(0.55, 0.55, 0.57, 1)
    love.graphics.rectangle('fill', 0, HUD_H - 2, W, 2)

    love.graphics.setFont(font(15))
    love.graphics.setColor(0.62, 0.62, 0.64, 1)
    love.graphics.print('SCORE', 40, 14)
    love.graphics.setFont(font(38))
    love.graphics.setColor(0.95, 0.95, 0.95, 1)
    love.graphics.print(tostring(score), 38, 34)

    printCentered('CIRCUS SPOTLIGHT', 22, W / 2, 32, C.white, 0.9)
    printCentered('DRAG INTO THE LIGHT', 13, W / 2, 58, C.gray, 0.8)

    love.graphics.setFont(font(15))
    love.graphics.setColor(0.62, 0.62, 0.64, 1)
    local label = 'ROTTEN EGGS'
    local lw = font(15):getWidth(label)
    love.graphics.print(label, W - 40 - lw, 14)
    for i = 1, 5 do
      local ex = W - 40 - (5 - i) * 30
      local wob = math.sin(now * 40 + i) * 3 * eggShake
      drawEggIcon(ex, 52 + wob, i <= eggs, 1.15)
    end
  end

  local function drawTitle()
    if state ~= 'title' and titleRise >= 1.0 then return end

    if state == 'title' then
      love.graphics.setColor(0, 0, 0, 0.55)
      love.graphics.rectangle('fill', 0, 0, W, H)
    end

    local y
    if state == 'title' then
      y = H * 0.24
    else
      local p = math.min(1, titleRise / 0.9)
      local e = 1 - (1 - p) ^ 3
      y = H * 0.24 + (-300 - H * 0.24) * e
    end

    local f = font(150)
    local label = 'GAME'
    local tw = f:getWidth(label)
    love.graphics.setFont(f)
    love.graphics.setColor(0.95, 0.95, 0.95, 1)
    love.graphics.print(label, W / 2 - tw / 2, y)

    printCentered('CIRCUS SPOTLIGHT', 24, W / 2, y + 176, C.gold)
    printCentered('DRAG PROPS WHILE THE STAGE IS DARK', 17, W / 2, y + 208, C.gray)

    if state == 'title' then
      printCentered('PERFORMERS IN THE LIGHT SCORE POINTS', 16,
        W / 2, H * 0.57, C.white, 0.85)
      printCentered('SLEEPING PERFORMERS + CANISTERS ARE CLUTTER', 16,
        W / 2, H * 0.62, C.white, 0.65)
      printCentered('EACH LIT CLUTTER ITEM ADDS ONE EGG - FIVE ENDS THE SHOW', 15,
        W / 2, H * 0.67, C.white, 0.60)
      local blink = 0.55 + 0.45 * math.sin(now * 3)
      printCentered('CLICK ANYWHERE TO START', 30, W / 2, H * 0.78, C.gold, blink)
    end
  end

  local function drawFloats()
    for i = 1, #floats do
      local f = floats[i]
      local a = math.min(1, f.life / 0.5)
      printCentered(f.text, f.size, f.x, f.y, f.color, a)
    end
  end

  local function drawOver()
    local a = math.min(1, overTimer / 0.35)
    love.graphics.setColor(0, 0, 0, 0.65 * a)
    love.graphics.rectangle('fill', 0, 0, W, H)
    local px, py, pw, ph = W / 2 - 280, 160, 560, 400
    love.graphics.setColor(0.06, 0.06, 0.07, a)
    love.graphics.rectangle('fill', px, py, pw, ph)
    love.graphics.setColor(0.85, 0.85, 0.87, a)
    love.graphics.setLineWidth(2)
    love.graphics.rectangle('line', px, py, pw, ph)
    printCentered('SHOW IS OVER', 48, W / 2, py + 64, C.white, a)
    printCentered('FINAL SCORE', 18, W / 2, py + 122, C.gray, 0.9 * a)
    printCentered(tostring(score), 90, W / 2, py + 188, C.gold, a)
    printCentered('FIVE ROTTEN EGGS', 17, W / 2, py + 258, C.egg, 0.9 * a)
    if overTimer > 0.55 then
      love.graphics.setColor(0.93, 0.93, 0.93, 1)
      confirmBtn:draw()
    end
  end

  ---------------------------------------------------------------------------
  -- Scene callbacks

  s.press = function (x, y)
    if state == 'title' then
      startGame()
      return
    end
    if state == 'over' then
      if overTimer > 0.55 then confirmBtn.press(x, y) end
      return
    end
    if state ~= 'playing' or dragging then return end

    -- Speech bubbles first.
    for i = #stagehands, 1, -1 do
      local h = stagehands[i]
      if h.prop and not h.carrying and not h.leaving then
        local bx, by = bubbleCenter(h)
        if distance(x, y, bx, by + 10) <= 42 then
          takeFromBubble(h, x, y)
          return
        end
      end
    end

    -- Performers are drawn above other props, so test them first.
    for i = #objects, 1, -1 do
      local o = objects[i]
      if o.kind == 'performer' and not o.held and o.fixture and o.fixture:testPoint(x, y) then
        print('[circus] grab ' .. o.kind)
        beginDrag(o, x, y)
        return
      end
    end
    for i = #objects, 1, -1 do
      local o = objects[i]
      if o.kind ~= 'performer' and not o.held and o.fixture and o.fixture:testPoint(x, y) then
        print('[circus] grab ' .. o.kind)
        beginDrag(o, x, y)
        return
      end
    end
  end

  s.hover = function (x, y)
  end

  s.move = function (x, y)
    if state == 'over' then
      confirmBtn.move(x, y)
      return
    end
    if state ~= 'playing' or dragging == nil then return end
    local o = dragging.obj
    dragging.moved = math.max(dragging.moved,
      distance(x, y, dragging.startX, dragging.startY))

    dragging.pointerX, dragging.pointerY = x, y

    local tx, ty = x + dragging.offX, y + dragging.offY
    if o.body then
      tx, ty = clampDragTarget(o, tx, ty)
    end
    dragging.targetX, dragging.targetY = tx, ty

    if o.body == nil then
      o.x, o.y = tx, ty
      if o.fromBubble then o.collide = fullyInside(o) end
      if o.fromBubble and fullyInside(o) then
        makeBody(o, o.x, o.y)
        if o.body then
          o.collide = true
          o.body:setLinearVelocity(0, 0)
          dragging.targetX, dragging.targetY = o.x, o.y
        end
      end
    end
  end

  s.release = function (x, y)
    if state == 'over' then
      confirmBtn.release(x, y)
      return
    end
    if state == 'playing' then
      finishDrag(x, y)
    end
  end



  s.update = function ()
    now = now + STEP
    eggShake = math.max(0, eggShake - STEP * 2.2)
    updateFloats(STEP)

    if state == 'playing' then
      updatePlaying(STEP)
    elseif state == 'over' then
      overTimer = overTimer + STEP
      confirmBtn.enabled = overTimer > 0.55
      confirmBtn:update()
    end
    updateDragTilt(STEP)
  end

  s.draw = function ()
    drawBackground()
    drawObjects()
    drawSpot()
    for i = 1, #stagehands do drawStagehand(stagehands[i]) end
    drawTitle()
    if state ~= 'title' then drawHUD() end
    drawFloats()

    love.graphics.setFont(font(14))
    love.graphics.setColor(0.55, 0.55, 0.57, 0.8)
    love.graphics.printf(
      'DRAG TO ARRANGE  |  CLICK A CANISTER TO SPRAY  |  PERFORMERS CANNOT BE DISCARDED',
      0, 703, W, 'center')

    if state == 'over' then drawOver() end
  end

  s.destroy = function ()
  end

  return s
end
