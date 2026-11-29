-- Circus spotlight: a small arranging-under-pressure game.
-- Stage viewed from the audience; drag props while the stage is dark, then
-- make sure the right things are under the spotlight when it fires.

local draw = require 'utils/draw'
local button = require 'utils/button'

local STEP = 1 / 240

local STAGE = { x = 32, y = 86, w = 1216, h = 614 }
local FLOOR_Y = 606
local PLAY = { x1 = 190, y1 = 170, x2 = 1090, y2 = 640 }
local HUD_H = 84
local GRAVITY = 9.81 * 64
local DRAG_TARGET_RANGE = 16
local DRAG_ANGULAR_DAMPING = 2
local PERFORMER_BALANCE_FREQ = 5
local PERFORMER_BALANCE_DAMPING = 0.8
local FATIGUE_TIME = 8
local DIZZY_TIME = 8
local DIZZY_IMPACT_SPEED = 720
local BALANCE_SPEED_LIMIT = 200
local BALANCE_BRAKING = 8
local TUTORIAL_WAIT = 2
local TUTORIAL_WARN = 5
local TUTORIAL_FREEZE_AT = 3
local TUTORIAL_RESULT_DELAY = 3
local TUTORIAL_DROP = { x = 640, y = FLOOR_Y - 30 }
-- CIRCUS_TUTORIAL enables the guided first show for this session.
local TUTORIAL_ENABLED = os.getenv('CIRCUS_TUTORIAL') ~= nil
local tutorialSeen = false

-- Hint lights swing quickly on a narrow ellipse around the spot.
local HINT = {
  rx = 100, ry = 38,
  spin = 2.6, drift = 0.8,
  scale = 1.35,
  join = 3.0, merge = 0.5,
  -- The main trio keeps a small spread; the fourth is a random extra.
  spread = { angle = 0.04, tilt = 0.04, spin = 0.015, drift = 0.06,
    track = 0.04, skew = 0.06, scale = 0.02 },
  fourth = {
    speed = 1.3,
    spread = { angle = 0.2, tilt = 0.2, spin = 0.15, drift = 0.5,
      track = 0.25, skew = 0.45, scale = 0.2 },
  },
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
  bigcrate = { shape = 'rect', w = 124, h = 124 },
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

local function circleHit(o, cx, cy, cr)
  if o.shape == 'circle' then
    local dx, dy = o.x - cx, o.y - cy
    return dx * dx + dy * dy <= (o.r + cr) ^ 2
  end
  local x, y = o.body:getLocalPoint(cx, cy)
  local dx = clamp(x, -o.w / 2, o.w / 2) - x
  local dy = clamp(y, -o.h / 2, o.h / 2) - y
  return dx * dx + dy * dy <= cr * cr
end

local function distance(ax, ay, bx, by)
  local dx, dy = ax - bx, ay - by
  return math.sqrt(dx * dx + dy * dy)
end

local function isDizzy(o)
  return o.held or o.awaitingLanding or o.dizzyTime > 0
end

local function canPerform(o)
  return o.fatigueTime == 0 and not isDizzy(o)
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
  local tutorial = nil
  local finishTutorial
  local world = nil
  local floorFixture
  local firstSpotDelay = 0
  local stagehandTimer = 0
  local performerCount = 0

  local confirmLabel = love.graphics.newText(font(34), 'CONFIRM')
  local confirmBtn = button(draw.enclose(confirmLabel, 240, 70), function ()
    resetToTitle()
  end)
  confirmBtn.x = W / 2
  confirmBtn.y = 492
  confirmBtn.enabled = false

  local closeLabel = love.graphics.newText(font(30), 'START SHOW')
  local closeBtn = button(draw.enclose(closeLabel, 260, 70), function ()
    if finishTutorial then finishTutorial() end
  end)
  closeBtn.x = W / 2
  closeBtn.y = 582
  closeBtn.enabled = false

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

  local function makeBody(o, active)
    o.body = love.physics.newBody(world, o.x, o.y, 'dynamic')
    o.body:setActive(active)
    -- Fast drags need continuous collision checks against other dynamic bodies.
    o.body:setBullet(true)
    -- Keep stacks active when the player moves a supporting prop.
    o.body:setSleepingAllowed(false)
    local shape
    if o.shape == 'circle' then
      shape = love.physics.newCircleShape(o.r)
    else
      shape = love.physics.newRectangleShape(o.w, o.h)
    end

    local density = 0.7
    if o.kind == 'ball' then density = 0.9
    elseif o.kind == 'plank' then density = 0.4
    elseif o.kind == 'crate' or o.kind == 'bigcrate' then density = 0.8
    end

    o.fixture = love.physics.newFixture(o.body, shape, density)
    o.fixture:setUserData(o)

    if o.kind == 'performer' then
      o.fixture:setFriction(0.6)
      o.fixture:setRestitution(0.05)
      o.body:setLinearDamping(0.4)
    elseif o.kind == 'ball' then
      o.fixture:setFriction(0.18)
      o.fixture:setRestitution(0.82)
      o.body:setLinearDamping(0.9)
      o.body:setAngularDamping(0.9)
    elseif o.kind == 'plank' then
      o.fixture:setFriction(1.1)
      o.fixture:setRestitution(0.05)
      o.body:setLinearDamping(0.2)
    elseif o.kind == 'crate' or o.kind == 'bigcrate' then
      o.fixture:setFriction(1.1)
      o.fixture:setRestitution(0.05)
      o.body:setLinearDamping(0.2)
    end
  end

  local function syncObject(o)
    o.x, o.y = o.body:getPosition()
    o.angle = o.body:getAngle()
  end

  local function touchingStage(o)
    for _, contact in ipairs(o.body:getContacts()) do
      if contact:isTouching() then
        local a, b = contact:getFixtures()
        local other = a == o.fixture and b or a
        if other == floorFixture or other:getUserData() then return true end
      end
    end
    return false
  end

  local function breakRide(p)
    p.rideJoint:destroy()
    p.rideJoint = nil
    p.knockedOff = nil
    p.riding.rider = nil
    p.riding = nil
  end

  local function newObject(kind, x, y)
    local def = KINDS[kind]
    local o = {
      kind = kind, x = x, y = y,
      shape = def.shape, r = def.r, w = def.w, h = def.h,
      held = false, angle = 0,
      seed = love.math.random() * math.pi * 2,
    }
    if kind == 'performer' then
      performerCount = performerCount + 1
      o.outfit = OUTFITS[(performerCount - 1) % #OUTFITS + 1]
      o.fatigueTime = 0
      o.dizzyTime = 0
      o.lean = 0
    end
    return o
  end

  local function addObject(kind, x, y)
    local o = newObject(kind, x, y)
    makeBody(o, true)
    objects[#objects + 1] = o
  end

  local function attachDragJoint(x, y)
    local o = dragging.obj
    local body = o.body
    if o.kind == 'performer' then body:setFixedRotation(true) end
    if o.shape == 'rect' then
      dragging.angularDamping = body:getAngularDamping()
      body:setAngularDamping(dragging.angularDamping + DRAG_ANGULAR_DAMPING)
    end
    local joint = love.physics.newMouseJoint(body, x, y)
    joint:setFrequency(32)
    joint:setDampingRatio(1)
    joint:setMaxForce(body:getMass() * 16000)
    dragging.joint = joint
    dragging.x, dragging.y = x, y
  end

  local function updateDragTarget()
    local joint = dragging.joint
    local _, _, x, y = joint:getAnchors()
    local dx, dy = dragging.x - x, dragging.y - y
    local gap = math.sqrt(dx * dx + dy * dy)
    -- Limit the pull distance after a large cursor jump to control acceleration.
    local scale = gap > DRAG_TARGET_RANGE and DRAG_TARGET_RANGE / gap or 1
    joint:setTarget(x + dx * scale, y + dy * scale)
  end

  local function endDrag()
    local o = dragging.obj
    o.held = false
    if dragging.offer then
      local h = dragging.offer
      h.carrying = false
      if h.age >= h.life then
        h.leaving = true
        h.leaveTimer = 0.6
      end
      o.body:destroy()
    else
      dragging.joint:destroy()
      if o.kind == 'performer' then
        o.body:setFixedRotation(false)
        o.awaitingLanding = not touchingStage(o)
      end
      if dragging.angularDamping then o.body:setAngularDamping(dragging.angularDamping) end
    end
    dragging = nil
  end

  ---------------------------------------------------------------------------
  -- Stagehands

  local PROP_WEIGHTS = {
    { 'performer', 30 },
    { 'ball', 9 },
    { 'plank', 8 },
    { 'crate', 15 },
    { 'bigcrate', 20 },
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
      local taken = false
      for i = 1, #stagehands do
        if stagehands[i].side == side then taken = true end
      end
      if not taken then free[#free + 1] = side end
    end
    if #free == 0 then return false end
    local side = free[love.math.random(1, #free)]
    local kind = randomPropKind()
    local h = {
      side = side, age = 0, life = 30, prop = kind,
      carrying = false, leaving = false, leaveTimer = 0,
      propObj = newObject(kind, 0, 0),
    }
    stagehands[#stagehands + 1] = h
    print(string.format('[circus] stagehand %s brings %s', side, kind))
    return true
  end

  local function takeFromBubble(h, x, y)
    if h.prop == nil or h.carrying or h.leaving then return end
    local kind = h.prop
    h.carrying = true
    local o = newObject(kind, x, y)
    if h.tutorial then o.outfit = h.propObj.outfit end
    makeBody(o, false)
    o.held = true
    dragging = { obj = o, offer = h }
    print(string.format('[circus] taking %s from %s bubble', kind, h.side))
  end

  local function placeOffer(x, y)
    local o, h = dragging.obj, dragging.offer
    o.x, o.y = x, y
    local hw, hh = o.r or o.w / 2, o.r or o.h / 2
    if x - hw < PLAY.x1 or x + hw > PLAY.x2
      or y - hh < PLAY.y1 or y + hh > FLOOR_Y then return end

    -- Test the inactive preview before it becomes a permanent stage fixture.
    o.body:setPosition(x, y)
    local clear = true
    world:queryBoundingBox(x - hw, y - hh, x + hw, y + hh, function (fixture)
      clear = love.physics.getDistance(o.fixture, fixture) > 0
      return clear
    end)
    if not clear then return end

    o.body:setActive(true)
    objects[#objects + 1] = o
    attachDragJoint(x, y)
    dragging.offer = nil
    h.prop = nil
    h.carrying = false
    h.leaving = true
    h.leaveTimer = 0.6
    print('[circus] prop placed: ' .. o.kind)
  end

  ---------------------------------------------------------------------------
  -- Spotlight

  local function newHintLight(angle, tilt, spread, speed)
    local function vary(amount)
      return 1 + (love.math.random() * 2 - 1) * amount
    end
    return {
      angle = angle + (love.math.random() * 2 - 1) * spread.angle,
      tilt = tilt + (love.math.random() * 2 - 1) * spread.tilt,
      spin = HINT.spin * (speed or 1) * vary(spread.spin),
      drift = HINT.drift * vary(spread.drift),
      rx = HINT.rx * vary(spread.track),
      ry = HINT.ry * vary(spread.track),
      skew = (love.math.random() * 2 - 1) * spread.skew,
      scale = HINT.scale * vary(spread.scale),
    }
  end

  local function newHintLights()
    local lights = {}
    local base = love.math.random() * math.pi * 2
    for i = 0, 2 do
      local a = base + i * math.pi * 2 / 3
      lights[i + 1] = newHintLight(a, a, HINT.spread)
    end
    lights[4] = newHintLight(
      love.math.random() * math.pi * 2,
      love.math.random() * math.pi * 2,
      HINT.fourth.spread, HINT.fourth.speed)
    return lights
  end

  local function spawnSpot()
    local high = love.math.random() < 0.35
    local r = high and 80 or 106
    local x = love.math.random(PLAY.x1 + r + 8, PLAY.x2 - r - 8)
    local yMax = high and 420 or PLAY.y2 - 80
    local y = love.math.random(PLAY.y1 + r + 30, yMax)
    spot = {
      phase = 'warn', t = 0,
      warn = 8.0, onDuration = 0.9, fadeDuration = 0.4,
      x = x, y = y, r = r, high = high, lights = newHintLights(),
    }
    print(string.format('[circus] spot %s at %d,%d r=%d',
      high and 'HIGH' or 'normal', x, y, r))
  end

  local function triggerGameOver()
    if state ~= 'playing' then return end
    state = 'over'
    overTimer = 0
    if dragging then endDrag() end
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
      if circleHit(o, spot.x, spot.y, spot.r) then
        if o.kind == 'performer' then
          if not canPerform(o) then
            debris[#debris + 1] = o
          else
            local mult = 1
            if spot.high then mult = mult * 2 end
            if o.riding then mult = mult * 2 end
            score = score + mult
            gained = gained + mult
            addFloat('+' .. mult, o.x, o.y - 52, C.gold, mult > 2 and 32 or 28)
            o.fatigueTime = FATIGUE_TIME
            print(string.format('[circus] performer scores %d (high=%s support=%s)',
              mult, tostring(spot.high), o.riding and o.riding.kind or 'none'))
          end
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
      firstSpotDelay = firstSpotDelay - dt
      if firstSpotDelay <= 0 then spawnSpot() end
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
      spawnSpot()
    end
  end

  ---------------------------------------------------------------------------
  -- Game lifecycle

  local function clearObjects()
    if dragging then endDrag() end
    for i = 1, #objects do objects[i].body:destroy() end
    objects = {}
  end

  resetToTitle = function ()
    clearObjects()
    state = 'title'
    spot = nil
    stagehands = {}
    floats = {}
    tutorial = nil
    score = 0
    eggs = 0
    eggShake = 0
    titleRise = 2
    overTimer = 0
    confirmBtn.enabled = false
    closeBtn.enabled = false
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
    firstSpotDelay = 3.2
    stagehandTimer = 6.5
    tutorial = nil
    closeBtn.enabled = false

    if TUTORIAL_ENABLED and not tutorialSeen then
      tutorial = { phase = 'offer', t = 0 }
      stagehands[1] = {
        side = 'left', age = 0, life = math.huge,
        prop = 'performer', carrying = false, leaving = false,
        leaveTimer = 0, tutorial = true,
        propObj = newObject('performer', 0, 0),
      }
      print('[circus] tutorial start')
      return
    end

    addObject('crate', 300, FLOOR_Y - 31)
    addObject('performer', 430, FLOOR_Y - 24)
    addObject('ball', 640, FLOOR_Y - 28)
    addObject('performer', 760, FLOOR_Y - 24)
    addObject('plank', 860, FLOOR_Y - 8)
    addObject('bigcrate', 1000, FLOOR_Y - 62)
    addObject('crate', 225, FLOOR_Y - 31)
    addObject('crate', 367, FLOOR_Y - 31)
    addObject('crate', 703, FLOOR_Y - 31)
    addObject('plank', 532, FLOOR_Y - 8)
    print('[circus] game start')
  end

  finishTutorial = function ()
    if tutorial == nil or tutorial.phase ~= 'rules' then return end
    tutorialSeen = true
    print('[circus] tutorial complete')
    startGame()
  end

  local function beginDrag(o, x, y)
    if o.riding then breakRide(o) end
    if o.rider then breakRide(o.rider) end
    o.held = true
    dragging = { obj = o }
    attachDragJoint(x, y)
  end

  local function finishDrag()
    endDrag()
  end

  local function canMount(p, support)
    local dx, dy = p.x - support.x, p.y - support.y
    return dy < 0 and math.abs(dx) <= p.r * 0.65
      and distance(p.x, p.y, support.x, support.y) <= p.r + support.r + 3
  end

  local function updatePerformers(dt)
    for i = 1, #objects do
      local o = objects[i]
      if o.kind == 'performer' then
        o.fatigueTime = math.max(0, o.fatigueTime - dt)
        o.dizzyTime = math.max(0, o.dizzyTime - dt)
      end
    end
  end

  ---------------------------------------------------------------------------
  -- Box2D world and contacts

  local function dizzyPerformer(o)
    if o.dizzyTime == 0 then
      addFloat('DIZZY!', o.x, o.y - 66, C.egg, 24)
      print('[circus] performer knocked dizzy')
    end
    o.dizzyTime = DIZZY_TIME
    -- Defer releasing the ride until Box2D unlocks the world.
    if o.riding then o.knockedOff = true end
  end

  local function preSolve(fa, fb, contact)
    if state ~= 'playing' then return end
    local a, b = fa:getUserData(), fb:getUserData()
    -- A rider and their support stay in contact while balancing.
    if a and b and (a.riding == b or b.riding == a) then return end
    local performerA = a and a.kind == 'performer'
    local performerB = b and b.kind == 'performer'
    if not performerA and not performerB then return end

    -- A performer has a circular fixture, so the contact has at most one point.
    local x, y = contact:getPositions()
    if not x then return end
    local nx, ny = contact:getNormal()
    local ax, ay = fa:getBody():getLinearVelocityFromWorldPoint(x, y)
    local bx, by = fb:getBody():getLinearVelocityFromWorldPoint(x, y)
    -- Contact-point velocities include rotation, so a tipping plank can hit
    -- hard at its end. Project onto the normal to measure closing speed.
    if (ax - bx) * nx + (ay - by) * ny < DIZZY_IMPACT_SPEED then return end
    if performerA then dizzyPerformer(a) end
    if performerB then dizzyPerformer(b) end
  end

  love.physics.setMeter(64)
  world = love.physics.newWorld(0, GRAVITY, true)
  world:setCallbacks(nil, nil, preSolve)

  local function staticBox(cx, cy, w, h)
    local body = love.physics.newBody(world, cx, cy, 'static')
    local shape = love.physics.newRectangleShape(w, h)
    local fixture = love.physics.newFixture(body, shape)
    fixture:setFriction(1)
    fixture:setRestitution(0.1)
    return fixture
  end

  -- A closed boundary keeps every admitted body on stage, including held props.
  local midX, midY = (PLAY.x1 + PLAY.x2) / 2, (PLAY.y1 + FLOOR_Y) / 2
  local playW, playH = PLAY.x2 - PLAY.x1, FLOOR_Y - PLAY.y1
  floorFixture = staticBox(midX, FLOOR_Y + 20, playW + 80, 40)
  staticBox(midX, PLAY.y1 - 20, playW + 80, 40)
  staticBox(PLAY.x1 - 20, midY, 40, playH)
  staticBox(PLAY.x2 + 20, midY, 40, playH)

  local function surfaceSpeed(support)
    local bestNormalY = 0.6
    local speed = 0
    for _, contact in ipairs(support.body:getContacts()) do
      if contact:isTouching() then
        local fa, fb = contact:getFixtures()
        local _, ny = contact:getNormal()
        local below = fb
        if fb == support.fixture then
          ny, below = -ny, fa
        end
        local x, y = contact:getPositions()
        if x and ny > bestNormalY then
          bestNormalY = ny
          speed = below:getBody():getLinearVelocityFromWorldPoint(x, y)
        end
      end
    end
    return speed
  end

  local function updateRideTarget(p, offset)
    local support = p.riding
    local span = p.r + support.r
    local height = math.sqrt(span * span - offset * offset)
    -- Keep the seat above the support even as the ball rotates.
    p.rideJoint:setLinearOffset(support.body:getLocalVector(offset, -height))
  end

  local function topple(p, vx)
    local direction = vx < 0 and -1 or 1
    dizzyPerformer(p)
    breakRide(p)
    p.lean = direction * 0.9
    local mass = p.body:getMass()
    p.body:applyLinearImpulse(direction * mass * 105, -mass * 60)
  end

  local function balanceSpeed(p)
    local supportVx = p.riding.body:getLinearVelocity()
    local riderVx = p.body:getLinearVelocity()
    return math.abs(riderVx) > math.abs(supportVx) and riderVx or supportVx
  end

  local function updateBalance(p, dt)
    local support = p.riding
    local fastest = balanceSpeed(p)
    if math.abs(fastest) > BALANCE_SPEED_LIMIT then
      topple(p, fastest)
      return
    end

    local slip = support.body:getLinearVelocity() - surfaceSpeed(support)
    local sway = love.math.noise(p.seed, now * 1.8) * 2 - 1
    local acceleration = -BALANCE_BRAKING * slip + sway * 15
    support.body:applyForce(support.body:getMass() * acceleration, 0)
    updateRideTarget(p, clamp(sway * 2 - slip * 0.018, -5, 5))
    local lean = clamp(sway * 0.20 - slip * 0.0014, -0.25, 0.25)
    p.lean = p.lean + (lean - p.lean) * math.min(1, dt * 12)
  end

  local function updateRiders()
    for i = 1, #objects do
      local b = objects[i]
      local canSupport = b.kind == 'ball' or (b.kind == 'performer' and not isDizzy(b))
      if canSupport and not b.held and b.rider == nil then
        for j = 1, #objects do
          local p = objects[j]
          if p.kind == 'performer' and canPerform(p)
            and p.riding == nil and canMount(p, b) then
            p.riding = b
            b.rider = p
            p.rideJoint = love.physics.newMotorJoint(b.body, p.body, 0.25, true)
            p.rideJoint:setMaxForce(p.body:getMass() * GRAVITY * 3)
            p.rideJoint:setMaxTorque(0)
            updateRideTarget(p, 0)
            local label = b.kind == 'ball' and 'BALL x2' or 'STACK x2'
            addFloat(label, p.x, p.y - 62, C.mint, 22)
            break
          end
        end
      end
    end
  end

  local function rightPerformer(p)
    if p.held then return end
    local body = p.body
    local angle = body:getAngle()
    local tilt = math.atan2(math.sin(angle), math.cos(angle))
    local angularVelocity = body:getAngularVelocity()
    local frequency = PERFORMER_BALANCE_FREQ
    body:applyTorque(-body:getInertia() * frequency
      * (frequency * tilt + 2 * PERFORMER_BALANCE_DAMPING * angularVelocity))
  end

  local function updatePerformerLean(p, dt)
    local lean = 0
    if p.held then
      local vx = p.body:getLinearVelocity()
      local _, _, grabX, grabY = dragging.joint:getAnchors()
      local pull = dragging.x - grabX
      local direction = grabY < p.y and 1 or -1
      lean = clamp(direction * (vx * 0.00065 + pull * 0.006), -0.18, 0.18)
    end
    p.lean = p.lean + (lean - p.lean) * math.min(1, dt * 9)
  end

  local function updatePhysics(dt)
    if dragging then
      if dragging.offer then
        placeOffer(dragging.obj.x, dragging.obj.y)
      else
        updateDragTarget()
      end
    end
    for i = 1, #objects do
      local p = objects[i]
      if p.kind == 'performer' then
        rightPerformer(p)
        if p.riding then
          updateBalance(p, dt)
        else
          updatePerformerLean(p, dt)
        end
      end
    end
    world:update(dt, 12, 8)
    for i = 1, #objects do syncObject(objects[i]) end
    for i = 1, #objects do
      local p = objects[i]
      if p.awaitingLanding and touchingStage(p) then p.awaitingLanding = false end
      local b = p.riding
      if b then
        local vx = balanceSpeed(p)
        if p.knockedOff then
          breakRide(p)
        elseif math.abs(vx) > BALANCE_SPEED_LIMIT then
          topple(p, vx)
        elseif distance(p.x, p.y, b.x, b.y - b.r - p.r) > p.r then
          breakRide(p)
        elseif b.kind == 'performer' and b.dizzyTime > 0 then
          topple(p, vx)
        end
      end
    end
    updateRiders()
  end

  local function updateStagehands(dt, allowSpawn)
    for i = #stagehands, 1, -1 do
      local h = stagehands[i]
      h.age = h.age + dt
      if h.leaving then
        h.leaveTimer = h.leaveTimer - dt
        if h.leaveTimer <= 0 then table.remove(stagehands, i) end
      elseif not h.tutorial and h.age >= h.life then
        if not h.carrying then
          h.leaving = true
          h.leaveTimer = 0.6
          print('[circus] stagehand ' .. h.side .. ' leaves')
        end
      end
    end

    if allowSpawn == false then return end
    stagehandTimer = stagehandTimer - dt
    if stagehandTimer <= 0 then
      if spawnStagehand() then
        stagehandTimer = 20 + love.math.random() * 8
      else
        stagehandTimer = 2.5
      end
    end
  end

  ---------------------------------------------------------------------------
  -- Tutorial

  local function tutorialPerformer()
    for i = 1, #objects do
      if objects[i].kind == 'performer' then return objects[i] end
    end
  end

  local function spawnTutorialSpot(p)
    local r = 106
    local lo, hi
    if p.x < W / 2 then
      lo = math.max(PLAY.x1 + r + 20, W * 0.62)
      hi = math.min(PLAY.x2 - r - 20, W * 0.80)
    else
      lo = math.max(PLAY.x1 + r + 20, W * 0.20)
      hi = math.min(PLAY.x2 - r - 20, W * 0.38)
    end
    spot = {
      phase = 'warn', t = 0,
      warn = TUTORIAL_WARN, onDuration = 0.9, fadeDuration = 0.4,
      x = love.math.random(lo, hi), y = FLOOR_Y - 60, r = r, high = false,
      lights = newHintLights(), tutorial = true,
      freezeAfter = TUTORIAL_FREEZE_AT, frozen = false,
    }
    print(string.format('[circus] tutorial spot at %d,%d r=%d', spot.x, spot.y, r))
  end

  local function updateTutorialSpot(dt)
    local p = tutorialPerformer()
    local inside = p ~= nil and circleHit(p, spot.x, spot.y, spot.r)
    local ready = inside and p and not p.held
    tutorial.inside = inside
    tutorial.frozen = not ready and spot.t >= spot.freezeAfter
    spot.frozen = tutorial.frozen
    spot.inside = inside
    if not tutorial.frozen then spot.t = spot.t + dt end
    if spot.t < spot.warn then return end

    if inside then
      score = score + 1
      addFloat('+1', p.x, p.y - 52, C.gold, 30)
    end
    spot.phase = 'on'
    spot.t = 0
    spot.frozen = false
    tutorial.phase = 'result'
    tutorial.t = 0
    tutorial.frozen = false
    if dragging then endDrag() end
    print(string.format('[circus] tutorial spotlight: score=%d', score))
  end

  local function updateTutorial(dt)
    updateStagehands(dt, false)

    if tutorial.phase == 'offer' then
      if tutorialPerformer() then
        tutorial.phase = 'placed'
        tutorial.t = 0
        print('[circus] tutorial performer placed')
      end
    elseif tutorial.phase == 'placed' then
      local p = tutorialPerformer()
      if p and not p.held then
        tutorial.t = tutorial.t + dt
        if tutorial.t >= TUTORIAL_WAIT then
          spawnTutorialSpot(p)
          tutorial.phase = 'warn'
          tutorial.t = 0
        end
      end
    elseif tutorial.phase == 'warn' then
      updateTutorialSpot(dt)
    elseif tutorial.phase == 'result' then
      tutorial.t = tutorial.t + dt
      if spot.phase == 'on' then
        spot.t = spot.t + dt
        if spot.t >= spot.onDuration then
          spot.phase = 'fade'
          spot.t = 0
        end
      elseif spot.phase == 'fade' then
        spot.t = math.min(spot.fadeDuration, spot.t + dt)
      end
      if tutorial.t >= TUTORIAL_RESULT_DELAY then
        tutorial.phase = 'rules'
        closeBtn.enabled = true
      end
    end
  end

  local function updatePlaying(dt)
    if titleRise < 1.2 then titleRise = titleRise + dt end
    updatePerformers(dt)
    updatePhysics(dt)
    if state ~= 'playing' then return end
    if tutorial then
      updateTutorial(dt)
    else
      updateStagehands(dt)
      updateSpot(dt)
    end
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
    local rotating = math.abs(o.lean) > 0.001 or math.abs(o.angle) > 0.001
    if rotating then
      local pivotX, pivotY = x, y + o.r
      if dragging and dragging.obj == o and dragging.joint then
        local _, _, grabX, grabY = dragging.joint:getAnchors()
        pivotX, pivotY = grabX, grabY
      end
      love.graphics.push()
      love.graphics.translate(pivotX, pivotY)
      love.graphics.rotate(o.lean)
      love.graphics.translate(x - pivotX, y - pivotY)
      love.graphics.rotate(o.angle)
      love.graphics.translate(-x, -y)
    end

    local dizzy = isDizzy(o)
    local wob = 0
    if dizzy then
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
    if o.fatigueTime > 0 and not dizzy then
      love.graphics.setLineWidth(1.5)
      love.graphics.line(px - 6, y - 25, px - 2, y - 25)
      love.graphics.line(px + 2, y - 25, px + 6, y - 25)
    else
      love.graphics.circle('fill', px - 4, y - 26, 1.7)
      love.graphics.circle('fill', px + 4, y - 26, 1.7)
    end

    love.graphics.setColor(outfit[1] * 0.75, outfit[2] * 0.75, outfit[3] * 0.75, 1)
    love.graphics.rectangle('fill', px - 9, y - 43, 18, 8, 2)

    if dizzy then
      love.graphics.setColor(1, 0.85, 0.3, 1)
      for i = 1, 3 do
        local a = now * 4 + i * 2.09
        love.graphics.circle('fill',
          px + math.cos(a) * 19, y - 42 + math.sin(a) * 4, 2.5)
      end
    elseif o.fatigueTime > 0 then
      printCentered('TIRED', 14, x, y - 55, C.white)
    end
    if rotating then love.graphics.pop() end
  end

  local function drawBall(o)
    local x, y, r = o.x, o.y, o.r
    love.graphics.setColor(0.92, 0.92, 0.92, 1)
    love.graphics.circle('fill', x, y, r)
    love.graphics.setColor(0.74, 0.18, 0.18, 1)
    love.graphics.setLineWidth(3)
    love.graphics.push()
    love.graphics.translate(x, y)
    love.graphics.rotate(o.angle)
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

  local function drawObjectRaw(o)
    if o.kind == 'performer' then
      drawPerformer(o)
    elseif o.kind == 'ball' then
      drawBall(o)
    elseif o.kind == 'plank' then
      drawPlank(o)
    elseif o.kind == 'crate' or o.kind == 'bigcrate' then
      drawCrate(o)
    end
  end

  local function drawObject(o)
    if not o.held then drawObjectRaw(o) end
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

    if dragging then
      local o = dragging.obj
      drawObjectRaw(o)
      if dragging.offer then
        love.graphics.setColor(0.95, 0.32, 0.28, 1)
      else
        love.graphics.setColor(0.55, 1, 0.65, 1)
      end
      love.graphics.setLineWidth(2)
      if o.shape == 'circle' then
        love.graphics.circle('line', o.x, o.y, o.r + 8)
      else
        love.graphics.push()
        love.graphics.translate(o.x, o.y)
        love.graphics.rotate(o.angle)
        love.graphics.rectangle('line', -o.w / 2 - 7, -o.h / 2 - 7,
          o.w + 14, o.h + 14, 4)
        love.graphics.pop()
      end
    end
  end

  ---------------------------------------------------------------------------
  -- Spotlight

  local function drawHintSpots(light)
    -- Pale, bigger versions of the spot; they merge into it at the end.
    local remain = spot.warn - spot.t
    local e = clamp((HINT.merge - remain) / HINT.merge, 0, 1)
    e = e * e * (3 - 2 * e)
    local count = remain > HINT.join and 3 or 4

    -- Centre only the main trio; the fourth light moves independently.
    local sumX, sumY = 0, 0
    for i, h in ipairs(spot.lights) do
      local phase = h.angle + spot.t * h.spin
      local track = h.tilt + spot.t * h.drift
      local tc, ts = math.cos(track), math.sin(track)
      local ox = math.cos(phase) * h.rx
      local oy = math.sin(phase) * h.ry
      local sx = ox + oy * h.skew
      h.x = spot.x + sx * tc - oy * ts
      h.y = spot.y + sx * ts + oy * tc
      -- The fourth light fades in as it joins.
      h.a = i == 4 and clamp((HINT.join - remain) / 0.3, 0, 1) or 1
      if i <= 3 then
        sumX = sumX + h.x
        sumY = sumY + h.y
      end
    end
    local shiftX = sumX / 3 - spot.x
    local shiftY = sumY / 3 - spot.y

    love.graphics.setBlendMode('add')
    for i = 1, count do
      local h = spot.lights[i]
      local x = h.x - shiftX
      local y = h.y - shiftY
      local r = spot.r * h.scale
      x = x + (spot.x - x) * e
      y = y + (spot.y - y) * e
      r = r + (spot.r - r) * e

      love.graphics.setColor(light[1], light[2], light[3], 0.05 * h.a)
      love.graphics.circle('fill', x, y, r)
    end
    love.graphics.setBlendMode('alpha')
  end

  local function drawSpot()
    if spot == nil then return end
    -- No visual difference between normal and high spots for now.
    local light = { 1.0, 0.93, 0.60 }
    local x, y, r = spot.x, spot.y, spot.r

    if spot.phase == 'warn' then
      drawHintSpots(light)
      if spot.tutorial then
        love.graphics.setColor(light[1], light[2], light[3], 0.9)
        love.graphics.setLineWidth(2)
        dashedCircle(x, y, r, 30, 0.55)
        if spot.frozen then
          local hint = spot.inside and 'RELEASE IN THE LIGHT' or 'DRAG INTO THE LIGHT'
          printCentered(hint, 16, x, y - r - 20, light)
        end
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
    if not h.tutorial then
      local remain = math.max(0, math.ceil(h.life - h.age))
      love.graphics.print(string.format('%ds', remain), bx - 10, by - bh / 2 + 7)
    end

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
      elseif preview.kind == 'crate' or preview.kind == 'bigcrate' then
        drawCrate(preview)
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
  -- Tutorial hints

  local function drawHand(x, y, alpha, scale)
    love.graphics.push()
    love.graphics.translate(x, y)
    love.graphics.scale(scale or 1)
    love.graphics.setColor(0.05, 0.05, 0.06, 0.45 * alpha)
    love.graphics.circle('fill', 2, 4, 24)
    love.graphics.setColor(1, 0.97, 0.84, alpha)
    love.graphics.rectangle('fill', -12, -4, 25, 26, 10)
    love.graphics.rectangle('fill', -12, -18, 5.5, 18, 2.75)
    love.graphics.rectangle('fill', -5.5, -22, 5.5, 22, 2.75)
    love.graphics.rectangle('fill', 1, -20, 5.5, 20, 2.75)
    love.graphics.rectangle('fill', 7.5, -15, 5.5, 16, 2.75)
    love.graphics.push()
    love.graphics.translate(-13, 8)
    love.graphics.rotate(-0.75)
    love.graphics.rectangle('fill', -9, -3.5, 13, 7, 3.5)
    love.graphics.pop()
    love.graphics.setColor(0.94, 0.62, 0.20, alpha)
    love.graphics.rectangle('fill', -12, 18, 25, 5, 2.5)
    love.graphics.pop()
  end

  local function drawHintHand(x1, y1, x2, y2, period)
    period = period or 1.7
    local cycle = (now % period) / period
    local t = math.min(1, cycle / 0.6)
    local ease = t * t * (3 - 2 * t)
    local alpha = math.min(1, cycle / 0.08)
    if cycle > 0.72 then
      alpha = alpha * math.max(0, 1 - (cycle - 0.72) / 0.28)
    end
    love.graphics.setColor(1, 0.86, 0.45, 0.55 * alpha)
    love.graphics.setLineWidth(2)
    love.graphics.circle('line', x2, y2, 16 + math.sin(now * 5) * 4)
    drawHand(
      x1 + (x2 - x1) * ease,
      y1 + (y2 - y1) * ease + math.sin(now * 9) * 2,
      alpha, 1)
  end

  local function drawTutorialHand()
    if tutorial == nil then return end
    if tutorial.phase == 'offer' then
      if dragging then return end
      local h = stagehands[1]
      if h == nil then return end
      local bx, by = bubbleCenter(h)
      drawHintHand(bx, by + 10, TUTORIAL_DROP.x, TUTORIAL_DROP.y, 1.7)
    elseif tutorial.phase == 'warn' and tutorial.frozen and not tutorial.inside then
      local p = tutorialPerformer()
      if p and spot then
        drawHintHand(p.x, p.y - 20, spot.x, spot.y, 1.4)
      end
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
      printCentered('TIRED OR DIZZY PERFORMERS ARE CLUTTER', 16,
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

  local function drawMiniPerformer(x, y, scale)
    love.graphics.push()
    love.graphics.translate(x, y)
    love.graphics.scale(scale)
    drawPerformer({ x = 0, y = 0, r = 24, outfit = OUTFITS[1],
      lean = 0, angle = 0, seed = 0, fatigueTime = 0, dizzyTime = 0,
      held = false })
    love.graphics.pop()
  end

  local function drawMiniBall(x, y, scale)
    love.graphics.push()
    love.graphics.translate(x, y)
    love.graphics.scale(scale)
    drawBall({ x = 0, y = 0, r = 28, angle = 0 })
    love.graphics.pop()
  end

  local function drawRules()
    love.graphics.setColor(0, 0, 0, 0.72)
    love.graphics.rectangle('fill', 0, 0, W, H)
    local px, py, pw, ph = W / 2 - 360, 84, 720, 552
    love.graphics.setColor(0.06, 0.06, 0.07, 1)
    love.graphics.rectangle('fill', px, py, pw, ph)
    love.graphics.setColor(0.85, 0.85, 0.87, 1)
    love.graphics.setLineWidth(2)
    love.graphics.rectangle('line', px, py, pw, ph)

    printCentered('HOW TO SCORE', 44, W / 2, py + 56, C.gold)
    printCentered('PUT PERFORMERS IN THE SPOTLIGHT', 16, W / 2, py + 100, C.gray, 0.9)

    local function rule(text, rowY)
      love.graphics.setFont(font(26))
      love.graphics.setColor(0.93, 0.93, 0.93, 1)
      love.graphics.print(text, 500, rowY - font(26):getHeight() / 2)
    end

    local row1 = py + 180
    drawMiniPerformer(400, row1, 0.7)
    rule('PERFORMER = 1 PT', row1)

    local row2 = py + 295
    drawMiniBall(400, row2 + 28, 0.55)
    drawMiniPerformer(400, row2 - 8, 0.55)
    rule('PERFORMER ON BALL = 2X PT', row2)

    local row3 = py + 410
    drawMiniPerformer(400, row3 + 20, 0.55)
    drawMiniPerformer(400, row3 - 20, 0.55)
    rule('STACKED PERFORMERS = 2X PT', row3)

    love.graphics.setColor(0.93, 0.93, 0.93, 1)
    closeBtn:draw()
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
    if tutorial and tutorial.phase == 'rules' then
      closeBtn.press(x, y)
      return
    end
    if tutorial and tutorial.phase == 'result' then return end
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
    if tutorial and tutorial.phase == 'rules' then
      closeBtn.move(x, y)
      return
    end
    if state ~= 'playing' or dragging == nil then return end
    if dragging.offer then
      placeOffer(x, y)
    else
      dragging.x, dragging.y = x, y
    end
  end

  s.release = function (x, y)
    if state == 'over' then
      confirmBtn.release(x, y)
      return
    end
    if tutorial and tutorial.phase == 'rules' then
      closeBtn.release(x, y)
      return
    end
    if state == 'playing' and dragging then
      if dragging.offer then placeOffer(x, y) end
      finishDrag()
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
    if tutorial and tutorial.phase == 'rules' then
      closeBtn:update()
    end
  end

  s.draw = function ()
    drawBackground()
    drawObjects()
    drawSpot()
    for i = 1, #stagehands do drawStagehand(stagehands[i]) end
    if tutorial then drawTutorialHand() end
    drawTitle()
    if state ~= 'title' then drawHUD() end
    drawFloats()

    love.graphics.setFont(font(14))
    love.graphics.setColor(0.55, 0.55, 0.57, 0.8)
    love.graphics.printf(
      'DRAG TO ARRANGE  |  EVERYTHING ON STAGE STAYS',
      0, 703, W, 'center')

    if state == 'over' then drawOver() end
    if tutorial and tutorial.phase == 'rules' then drawRules() end
  end

  s.destroy = function ()
  end

  return s
end
