-- Circus spotlight: a small arranging-under-pressure game.
-- Stage viewed from the audience; drag props while the stage is dark, then
-- make sure the right things are under the spotlight when it fires.

local draw = require 'utils/draw'
local button = require 'utils/button'
local CFG = require 'circus_config'

local STEP = 1 / 240

local STAGE = CFG.stage
local FLOOR_Y = CFG.floorY
local PLAY = CFG.play
local HUD_H = CFG.hudH
local GRAVITY = CFG.gravity
local KINDS = CFG.kinds
local OUTFITS = CFG.outfits
local C = CFG.colors
local PHYSICS = CFG.physics
local DRAG = CFG.drag
local PERFORMER = CFG.performer
local STAGEHAND = CFG.stagehand
local TUTORIAL = CFG.tutorial
local SPOT = CFG.spotlight
local HINT = SPOT.hint
local REQUEST = CFG.request
local EGG_MAX = CFG.eggs.max
local BG = CFG.background
local TRUMPET = CFG.trumpet

-- CIRCUS_TUTORIAL enables the guided first show for this session.
local TUTORIAL_ENABLED = os.getenv(TUTORIAL.env) ~= nil
local tutorialSeen = false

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
  local ART_SCALE = W / STAGEHAND.art.canvas
  local STAFF_W = STAGEHAND.art.width * ART_SCALE
  local STAFF_H = STAGEHAND.art.height * ART_SCALE

  local resetToTitle

  local state = 'title'
  local now = 0
  local score = 0
  local eggs = 0
  local eggShake = 0
  local titleRise = 2
  local overTimer = 0
  local bgIndex = 1
  local bgTimer = 0

  local objects = {}
  local floats = {}
  local stagehands = {}
  local dragging = nil
  local spots = {}
  local tutorialSpot = nil
  local tutorial = nil
  local finishTutorial
  local world = nil
  local floorFixture
  local showTime = 0
  local spotSpawnTimer = 0
  local stagehandTimer = 0
  local performerCount = 0
  local requests = {}
  local requestTimer = 0
  local requestSerial = 0

  local function rampProgress(duration)
    return clamp(showTime / duration, 0, 1)
  end

  local function updateBackground(dt)
    if bgIndex >= #BG.sequence then return end
    bgTimer = bgTimer + dt
    if bgTimer >= BG.step then
      bgIndex = bgIndex + 1
      bgTimer = 0
    end
  end

  local function spotFrequencyMultiplier()
    return 1 + (SPOT.maxFrequencyMultiplier - 1) * rampProgress(SPOT.rampTime)
  end

  local function currentSpotInterval()
    return SPOT.baseInterval / spotFrequencyMultiplier()
  end

  local function currentFatigueDuration()
    return currentSpotInterval() * PERFORMER.fatigueIntervalMultiplier
  end

  local function currentRequestDelay()
    local p = rampProgress(REQUEST.rampTime)
    return REQUEST.delayStart + (REQUEST.delayEnd - REQUEST.delayStart) * p
  end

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

    local def = KINDS[o.kind]
    o.fixture = love.physics.newFixture(o.body, shape, def.density)
    o.fixture:setUserData(o)
    o.fixture:setFriction(def.friction)
    o.fixture:setRestitution(def.restitution)
    o.body:setLinearDamping(def.linearDamping)
    if def.angularDamping then o.body:setAngularDamping(def.angularDamping) end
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

  local function newObject(kind, x, y, outfitIndex)
    local def = KINDS[kind]
    local o = {
      kind = kind, x = x, y = y,
      shape = def.shape, r = def.r, w = def.w, h = def.h,
      held = false, angle = 0,
      seed = love.math.random() * math.pi * 2,
    }
    if kind == 'performer' then
      if outfitIndex then
        o.outfitIndex = outfitIndex
      else
        performerCount = performerCount + 1
        o.outfitIndex = (performerCount - 1) % #OUTFITS + 1
      end
      o.outfit = OUTFITS[o.outfitIndex]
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
      body:setAngularDamping(dragging.angularDamping + DRAG.angularDamping)
    end
    local joint = love.physics.newMouseJoint(body, x, y)
    joint:setFrequency(DRAG.jointFrequency)
    joint:setDampingRatio(DRAG.jointDamping)
    joint:setMaxForce(body:getMass() * DRAG.maxForce)
    dragging.joint = joint
    dragging.x, dragging.y = x, y
  end

  local function updateDragTarget()
    local joint = dragging.joint
    local _, _, x, y = joint:getAnchors()
    local dx, dy = dragging.x - x, dragging.y - y
    local gap = math.sqrt(dx * dx + dy * dy)
    -- Limit the pull distance after a large cursor jump to control acceleration.
    local scale = gap > DRAG.targetRange and DRAG.targetRange / gap or 1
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
        h.leaveTimer = STAGEHAND.leaveTime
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

  local function randomPropKind()
    local weights = STAGEHAND.propWeights
    local total = 0
    for i = 1, #weights do total = total + weights[i][2] end
    local r = love.math.random() * total
    for i = 1, #weights do
      r = r - weights[i][2]
      if r <= 0 then return weights[i][1] end
    end
    return 'performer'
  end

  local function staffPose(h)
    local outDir = h.side == 'left' and -1 or 1
    local leaveP = h.leaving and (1 - h.leaveTimer / STAGEHAND.leaveTime) or 0
    local artX = h.side == 'right' and STAGEHAND.art.rightX
      or STAGEHAND.art.canvas - STAGEHAND.art.rightX
    return artX * ART_SCALE + outDir * leaveP * STAGEHAND.leaveSlide,
      STAGEHAND.art.bottomY * ART_SCALE, outDir
  end

  -- The speech bubble is baked into the staff-bubble sprite; keep clicks on it.
  local function bubbleCenter(h)
    local x, y = staffPose(h)
    local offX = STAGEHAND.art.bubbleX * ART_SCALE
    local offY = STAGEHAND.art.bubbleY * ART_SCALE
    if h.side == 'right' then
      return x - STAFF_W + offX, y - STAFF_H + offY
    end
    return x + STAFF_W - offX, y - STAFF_H + offY
  end

  local function spawnStagehand()
    if #stagehands >= STAGEHAND.max then return false end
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
      side = side, age = 0, life = STAGEHAND.life, prop = kind,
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
    -- Keep the previewed color: the bubble promised this exact performer.
    local o = newObject(kind, x, y, h.propObj.outfitIndex)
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
    h.leaveTimer = STAGEHAND.leaveTime
    print('[circus] prop placed: ' .. o.kind)
  end

  ---------------------------------------------------------------------------
  -- Trumpet

  local function dropTrumpet(p)
    local t = p.trumpet
    if t == nil then return end
    p.trumpet = nil
    t.carriedBy = nil
    t.held = false

    local dir = p.x < W / 2 and 1 or -1
    local tx = clamp(p.x + dir * TRUMPET.dropOffset,
      PLAY.x1 + t.w / 2 + 2, PLAY.x2 - t.w / 2 - 2)
    t.body:setPosition(tx, p.y + TRUMPET.dropYOffset)
    t.body:setAngle(0)
    t.body:setLinearVelocity(0, 0)
    t.body:setAngularVelocity(0)
    t.body:setActive(true)
    t.angle = 0
    t.pickupCooldown = TRUMPET.pickupCooldown
    print('[circus] trumpet dropped')
  end

  local function pickupTrumpet(p, t)
    if p.trumpet or t.carriedBy then return end
    p.trumpet = t
    t.carriedBy = p
    t.held = true
    t.body:setActive(false)
    addFloat('TOOT!', p.x, p.y - 70, C.gold, 20)
    print('[circus] performer picks up trumpet')
  end

  local function updateTrumpets(dt)
    for i = 1, #objects do
      local t = objects[i]
      if t.kind == 'trumpet' then
        if t.pickupCooldown and t.pickupCooldown > 0 then
          t.pickupCooldown = math.max(0, t.pickupCooldown - dt)
        end
        if not t.carriedBy and not t.held then
          local chosen
          for _, contact in ipairs(t.body:getContacts()) do
            if contact:isTouching() then
              local fa, fb = contact:getFixtures()
              local other = (fa == t.fixture and fb or fa):getUserData()
              if other and other.kind == 'performer' and not other.held
                and not other.trumpet
                and (not t.pickupCooldown or t.pickupCooldown <= 0) then
                chosen = other
                break
              end
            end
          end
          if chosen then pickupTrumpet(chosen, t) end
        end
      end
    end
  end

  ---------------------------------------------------------------------------
  -- Audience wishes

  local function requestCenter(r)
    return REQUEST.slots[r.slot], REQUEST.y
  end

  local function performerStackDepth(p)
    local depth = 1
    local support = p.riding
    while support and support.kind == 'performer' do
      depth = depth + 1
      support = support.riding
    end
    -- A scoring performer can be anywhere in the stack, so count riders too.
    local rider = p.rider
    while rider do
      depth = depth + 1
      rider = rider.rider
    end
    return depth
  end

  local function randomRequestKind()
    local weights = REQUEST.weights
    local total = 0
    for i = 1, #weights do total = total + weights[i][2] end
    local r = love.math.random() * total
    for i = 1, #weights do
      r = r - weights[i][2]
      if r <= 0 then return weights[i][1] end
    end
    return 'color'
  end

  -- Ask for a color that is already on stage so the wish is always reachable.
  local function randomRequestColor(ignore)
    local present = {}
    for i = 1, #objects do
      local o = objects[i]
      if o.kind == 'performer' and o.outfitIndex then present[o.outfitIndex] = true end
    end
    local available, untaken = {}, {}
    for i = 1, #OUTFITS do
      if present[i] then
        available[#available + 1] = i
        local taken = false
        for j = 1, #requests do
          local r = requests[j]
          if r ~= ignore and r.colorIndex == i and not r.leaving then
            taken = true
          end
        end
        if not taken then untaken[#untaken + 1] = i end
      end
    end
    local pool = #untaken > 0 and untaken or available
    if #pool == 0 then
      for i = 1, #OUTFITS do pool[#pool + 1] = i end
    end
    return pool[love.math.random(1, #pool)]
  end

  -- True when satisfying `a` would also satisfy `b`. Avoids redundant wishes.
  local function kindImplies(a, b)
    if a == b then return true end
    if a == 'higher' and b == 'high' then return true end
    if a == 'stack3' and (b == 'stack2' or b == 'duo') then return true end
    if a == 'stack2' and b == 'duo' then return true end
    return false
  end

  local function requestImplies(a, b)
    local base
    if b.kind == 'color' then
      base = a.colorIndex ~= nil and a.colorIndex == b.colorIndex
    elseif a.kind == 'color' then
      base = false
    elseif not kindImplies(a.kind, b.kind) then
      base = false
    elseif b.colorIndex == nil then
      base = true
    else
      base = a.colorIndex == b.colorIndex
    end
    if not base then return false end
    if b.alsoTrumpet and not a.alsoTrumpet then return false end
    return true
  end

  local function wishConflicts(kind, colorIndex, alsoTrumpet, ignore)
    local candidate = {
      kind = kind, colorIndex = colorIndex, alsoTrumpet = alsoTrumpet,
    }
    for i = 1, #requests do
      local other = requests[i]
      if other ~= ignore
        and (requestImplies(candidate, other) or requestImplies(other, candidate)) then
        return true
      end
    end
    return false
  end

  local function rollAudienceWish(ignore)
    for _ = 1, REQUEST.maxRolls do
      local kind = randomRequestKind()
      local colorIndex
      if kind == 'color' or love.math.random() < REQUEST.colorChance then
        colorIndex = randomRequestColor(ignore)
      end
      local alsoTrumpet = love.math.random() < REQUEST.trumpetChance
      if not wishConflicts(kind, colorIndex, alsoTrumpet, ignore) then
        return kind, colorIndex, alsoTrumpet
      end
    end
    return nil
  end

  local function newAudienceRequest(slot, ignore)
    local kind, colorIndex, alsoTrumpet = rollAudienceWish(ignore)
    if kind == nil then return nil end
    requestSerial = requestSerial + 1
    return {
      kind = kind, colorIndex = colorIndex, alsoTrumpet = alsoTrumpet,
      slot = slot, serial = requestSerial,
      age = 0, leaving = false, leaveTimer = 0,
    }
  end

  local function printAudienceWish(r)
    print(string.format('[circus] audience wish %d at %.1fs: %s%s%s',
      r.serial, now, r.kind,
      r.colorIndex and (' color=' .. r.colorIndex) or '',
      r.alsoTrumpet and ' trumpet' or ''))
  end

  local function anyColor(set)
    for _ in pairs(set) do return true end
    return false
  end

  local function wishMet(r, stats)
    local color = r.colorIndex
    local function ok(set)
      if color then return set[color] == true end
      return anyColor(set)
    end

    if r.kind == 'color' then
      return r.colorIndex ~= nil
        and ok(r.alsoTrumpet and stats.trumpetColors or stats.colors)
    elseif r.kind == 'ball' then
      return ok(r.alsoTrumpet and stats.ballTrumpetColors or stats.ballColors)
    elseif r.kind == 'high' then
      return ok(r.alsoTrumpet and stats.highTrumpetColors or stats.highColors)
    elseif r.kind == 'higher' then
      return ok(r.alsoTrumpet and stats.higherTrumpetColors or stats.higherColors)
    elseif r.kind == 'duo' then
      if stats.count < 2 then return false end
      if color then
        local set = r.alsoTrumpet and stats.trumpetColors or stats.colors
        return set[color] == true
      end
      if r.alsoTrumpet then return anyColor(stats.trumpetColors) end
      return true
    elseif r.kind == 'stack2' then
      return ok(r.alsoTrumpet and stats.stack2TrumpetColors or stats.stack2Colors)
    elseif r.kind == 'stack3' then
      return ok(r.alsoTrumpet and stats.stack3TrumpetColors or stats.stack3Colors)
    end
    return false
  end

  local function checkRequests(stats)
    for i = 1, #requests do
      local r = requests[i]
      if not r.leaving and wishMet(r, stats) then
        r.leaving = true
        r.leaveTimer = REQUEST.fadeOut
        local x, y = requestCenter(r)
        addFloat('YAY!', x, y - REQUEST.yayOffset, C.mint, REQUEST.yaySize)
        print(string.format('[circus] audience wish %d granted: %s', r.serial, r.kind))
      end
    end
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

  local function spotPositionClear(x, y)
    local limit = STAGE.w * SPOT.minSeparationFactor
    local limitSq = limit * limit
    for i = 1, #spots do
      local s = spots[i]
      local dx, dy = x - s.x, y - s.y
      if dx * dx + dy * dy < limitSq then return false end
    end
    return true
  end

  local function findSpotPosition(r, high)
    local xMin = PLAY.x1 + r + SPOT.sideMargin
    local xMax = PLAY.x2 - r - SPOT.sideMargin
    local yMin = PLAY.y1 + r + SPOT.minYOffset
    local yMax = high and SPOT.highYMax or PLAY.y2 - SPOT.bottomMargin

    for _ = 1, SPOT.positionTries do
      local x = love.math.random(xMin, xMax)
      local y = love.math.random(yMin, yMax)
      if spotPositionClear(x, y) then return x, y end
    end

    -- Deterministic fallback if random attempts keep landing near live spots.
    for y = yMin, yMax, SPOT.positionGridStep do
      for x = xMin, xMax, SPOT.positionGridStep do
        if spotPositionClear(x, y) then return x, y end
      end
    end
    return nil
  end

  local function spawnSpot()
    local high = love.math.random() < SPOT.highChance
    local r = high and SPOT.highRadius or SPOT.normalRadius
    local x, y = findSpotPosition(r, high)
    if x == nil then
      print('[circus] no room for another spot')
      return false
    end

    spots[#spots + 1] = {
      phase = 'warn', t = 0,
      warn = SPOT.warn, onDuration = SPOT.onDuration, fadeDuration = SPOT.fadeDuration,
      x = x, y = y, r = r, high = high, lights = newHintLights(),
    }
    print(string.format('[circus] spot %s at %d,%d r=%d t=%.1f',
      high and 'HIGH' or 'normal', x, y, r, showTime))
    return true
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
    eggs = math.min(EGG_MAX, eggs + 1)
    eggShake = 1
    addFloat('EGG +1', x, y, C.egg, 24)
    print(string.format('[circus] rotten egg (%d/%d)', eggs, EGG_MAX))
    if eggs >= EGG_MAX then triggerGameOver() end
  end

  local function updateRequests(dt)
    for i = #requests, 1, -1 do
      local r = requests[i]
      r.age = r.age + dt
      if r.leaving then
        r.leaveTimer = r.leaveTimer - dt
        if r.leaveTimer <= 0 then table.remove(requests, i) end
      end
    end
    if state ~= 'playing' or tutorial then return end

    requestTimer = requestTimer - dt
    if requestTimer > 0 then return end

    local active = 0
    for i = 1, #requests do
      if not requests[i].leaving then active = active + 1 end
    end
    if active >= REQUEST.max then
      -- A full house costs an egg, and the oldest wish is pushed out.
      local oldest
      for i = 1, #requests do
        local r = requests[i]
        if not r.leaving and (oldest == nil or r.serial < oldest.serial) then
          oldest = r
        end
      end
      if oldest then
        local slot = oldest.slot
        local cx, cy = requestCenter(oldest)
        local oldIndex
        for i = #requests, 1, -1 do
          if requests[i] == oldest then
            oldIndex = i
            table.remove(requests, i)
          end
        end
        local fresh = newAudienceRequest(slot, oldest)
        if fresh == nil then
          table.insert(requests, oldIndex or (#requests + 1), oldest)
          requestTimer = REQUEST.retryDelay
          print('[circus] no compatible wish for the full house; retrying')
          return
        end
        requests[#requests + 1] = fresh
        print(string.format(
          '[circus] %d wishes waiting: wish %d replaced, egg added',
          REQUEST.max, oldest.serial))
        printAudienceWish(fresh)
        addEgg(cx, cy - REQUEST.eggOffset)
      end
      requestTimer = currentRequestDelay()
      return
    end

    local used = {}
    for i = 1, #requests do used[requests[i].slot] = true end
    for i = 1, #REQUEST.slotOrder do
      local slot = REQUEST.slotOrder[i]
      if not used[slot] then
        local fresh = newAudienceRequest(slot)
        if fresh == nil then
          requestTimer = REQUEST.retryDelay
          print('[circus] no compatible wish; retrying')
          return
        end
        requests[#requests + 1] = fresh
        printAudienceWish(fresh)
        requestTimer = currentRequestDelay()
        return
      end
    end
    requestTimer = REQUEST.retryDelay
  end

  local function resolveSpot(s)
    local debris = {}
    local performed = {}
    local gained = 0
    for i = 1, #objects do
      local o = objects[i]
      if circleHit(o, s.x, s.y, s.r) then
        if o.kind == 'performer' then
          if not canPerform(o) then
            debris[#debris + 1] = o
          else
            local mult = 1
            if s.high then mult = mult * CFG.score.highMultiplier end
            if o.riding then mult = mult * CFG.score.ridingMultiplier end
            if o.trumpet then mult = mult * CFG.score.trumpetMultiplier end
            score = score + mult
            gained = gained + mult
            performed[#performed + 1] = o
            addFloat('+' .. mult, o.x, o.y - 52, C.gold, mult > 2 and 32 or 28)
            local fatigue = currentFatigueDuration()
            o.fatigueTime = fatigue
            print(string.format(
              '[circus] performer scores %d (high=%s support=%s trumpet=%s height=%.0f interval=%.2f fatigue=%.2f)',
              mult, tostring(s.high), o.riding and o.riding.kind or 'none',
              tostring(o.trumpet ~= nil), FLOOR_Y - (o.y + o.r),
              currentSpotInterval(), fatigue))
          end
        end
      end
    end

    local stats = {
      count = #performed, colors = {},
      ballColors = {}, stack2Colors = {}, stack3Colors = {},
      highColors = {}, higherColors = {}, trumpetColors = {},
      ballTrumpetColors = {}, stack2TrumpetColors = {}, stack3TrumpetColors = {},
      highTrumpetColors = {}, higherTrumpetColors = {},
    }
    for i = 1, #performed do
      local p = performed[i]
      local depth = performerStackDepth(p)
      local height = FLOOR_Y - (p.y + p.r)
      local color = p.outfitIndex
      local trumpet = p.trumpet ~= nil
      stats.colors[color] = true
      if trumpet then stats.trumpetColors[color] = true end
      if p.riding and p.riding.kind == 'ball' then
        stats.ballColors[color] = true
        if trumpet then stats.ballTrumpetColors[color] = true end
      end
      if depth >= 2 then
        stats.stack2Colors[color] = true
        if trumpet then stats.stack2TrumpetColors[color] = true end
      end
      if depth >= 3 then
        stats.stack3Colors[color] = true
        if trumpet then stats.stack3TrumpetColors[color] = true end
      end
      if height >= REQUEST.highHeight then
        stats.highColors[color] = true
        if trumpet then stats.highTrumpetColors[color] = true end
      end
      if height >= REQUEST.higherHeight then
        stats.higherColors[color] = true
        if trumpet then stats.higherTrumpetColors[color] = true end
      end
    end
    checkRequests(stats)

    for i = 1, #debris do
      if state ~= 'playing' then break end
      addEgg(debris[i].x, debris[i].y - 46 - (i - 1) * 32)
    end
    print(string.format('[circus] spot resolved: +%d score, eggs=%d, debris=%d',
      gained, eggs, #debris))
  end

  local function updateSpots(dt)
    for i = #spots, 1, -1 do
      local s = spots[i]
      s.t = s.t + dt
      if s.phase == 'warn' and s.t >= s.warn then
        s.phase = 'on'
        s.t = 0
        resolveSpot(s)
        if state ~= 'playing' then return end
      elseif s.phase == 'on' and s.t >= s.onDuration then
        s.phase = 'fade'
        s.t = 0
      elseif s.phase == 'fade' and s.t >= s.fadeDuration then
        table.remove(spots, i)
      end
    end

    spotSpawnTimer = spotSpawnTimer - dt
    if spotSpawnTimer <= 0 then
      if spawnSpot() then
        spotSpawnTimer = currentSpotInterval()
      else
        spotSpawnTimer = SPOT.retryDelay
      end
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
    spots = {}
    tutorialSpot = nil
    spotSpawnTimer = 0
    showTime = 0
    stagehands = {}
    floats = {}
    requests = {}
    requestTimer = currentRequestDelay()
    tutorial = nil
    score = 0
    eggs = 0
    eggShake = 0
    titleRise = 2
    overTimer = 0
    bgIndex = 1
    bgTimer = 0
    confirmBtn.enabled = false
    closeBtn.enabled = false
  end

  local function startGame()
    clearObjects()
    if state == 'title' then
      bgIndex = 2
      bgTimer = 0
    end
    state = 'playing'
    score = 0
    eggs = 0
    eggShake = 0
    overTimer = 0
    titleRise = 0
    spots = {}
    tutorialSpot = nil
    spotSpawnTimer = SPOT.firstDelay
    showTime = 0
    stagehands = {}
    floats = {}
    requests = {}
    requestTimer = currentRequestDelay()
    requestSerial = 0
    performerCount = 0
    stagehandTimer = STAGEHAND.initialTimer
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

    for i = 1, #CFG.openingProps do
      local p = CFG.openingProps[i]
      addObject(p[1], p[2], p[3])
    end
    print('[circus] game start')
  end

  finishTutorial = function ()
    if tutorial == nil or tutorial.phase ~= 'rules' then return end
    tutorialSeen = true
    print('[circus] tutorial complete')
    startGame()
  end

  local function beginDrag(o, x, y)
    if o.trumpet then dropTrumpet(o) end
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
    return dy < 0 and math.abs(dx) <= p.r * PERFORMER.mount.dxFactor
      and distance(p.x, p.y, support.x, support.y)
        <= p.r + support.r + PERFORMER.mount.gap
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
    o.dizzyTime = PERFORMER.dizzyTime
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
    if (ax - bx) * nx + (ay - by) * ny < PERFORMER.dizzyImpactSpeed then return end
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
    fixture:setFriction(PHYSICS.wall.friction)
    fixture:setRestitution(PHYSICS.wall.restitution)
    return fixture
  end

  -- A closed boundary keeps every admitted body on stage, including held props.
  local midX, midY = (PLAY.x1 + PLAY.x2) / 2, (PLAY.y1 + FLOOR_Y) / 2
  local playW, playH = PLAY.x2 - PLAY.x1, FLOOR_Y - PLAY.y1
  local wall = PHYSICS.wall
  floorFixture = staticBox(midX, FLOOR_Y + wall.inset, playW + wall.thickness * 2, wall.thickness)
  staticBox(midX, PLAY.y1 - wall.inset, playW + wall.thickness * 2, wall.thickness)
  staticBox(PLAY.x1 - wall.inset, midY, wall.thickness, playH)
  staticBox(PLAY.x2 + wall.inset, midY, wall.thickness, playH)

  local function surfaceSpeed(support)
    local bestNormalY = PHYSICS.surfaceNormalThreshold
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
    p.lean = direction * PERFORMER.topple.lean
    local mass = p.body:getMass()
    p.body:applyLinearImpulse(direction * mass * PERFORMER.topple.impulseX,
      -mass * PERFORMER.topple.impulseY)
  end

  local function balanceSpeed(p)
    local supportVx = p.riding.body:getLinearVelocity()
    local riderVx = p.body:getLinearVelocity()
    return math.abs(riderVx) > math.abs(supportVx) and riderVx or supportVx
  end

  local function updateBalance(p, dt)
    local support = p.riding
    local fastest = balanceSpeed(p)
    local bal = PERFORMER.balance
    if math.abs(fastest) > bal.speedLimit then
      topple(p, fastest)
      return
    end

    local slip = support.body:getLinearVelocity() - surfaceSpeed(support)
    local sway = love.math.noise(p.seed, now * bal.swayFrequency) * 2 - 1
    local acceleration = -bal.braking * slip + sway * bal.swayForce
    support.body:applyForce(support.body:getMass() * acceleration, 0)
    updateRideTarget(p, clamp(sway * bal.swayOffset - slip * bal.slipOffset,
      -bal.rideOffsetLimit, bal.rideOffsetLimit))
    local lean = clamp(sway * bal.leanSway - slip * bal.leanSlip,
      -bal.leanLimit, bal.leanLimit)
    p.lean = p.lean + (lean - p.lean) * math.min(1, dt * bal.leanFollow)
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
            p.rideJoint = love.physics.newMotorJoint(b.body, p.body,
              PERFORMER.mount.jointFrequency, true)
            p.rideJoint:setMaxForce(p.body:getMass() * GRAVITY
              * PERFORMER.mount.rideMaxForceGravity)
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
    local frequency = PERFORMER.selfRightFrequency
    body:applyTorque(-body:getInertia() * frequency
      * (frequency * tilt + 2 * PERFORMER.selfRightDamping * angularVelocity))
  end

  local function updatePerformerLean(p, dt)
    local lean = 0
    if p.held then
      local held = PERFORMER.heldLean
      local vx = p.body:getLinearVelocity()
      local _, _, grabX, grabY = dragging.joint:getAnchors()
      local pull = dragging.x - grabX
      local direction = grabY < p.y and 1 or -1
      lean = clamp(direction * (vx * held.velocity + pull * held.pull),
        -held.limit, held.limit)
    end
    p.lean = p.lean + (lean - p.lean)
      * math.min(1, dt * PERFORMER.heldLean.follow)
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
    world:update(dt, PHYSICS.velocityIterations, PHYSICS.positionIterations)
    for i = 1, #objects do syncObject(objects[i]) end
    for i = 1, #objects do
      local p = objects[i]
      if p.awaitingLanding and touchingStage(p) then p.awaitingLanding = false end
      local b = p.riding
      if b then
        local vx = balanceSpeed(p)
        if p.knockedOff then
          breakRide(p)
        elseif math.abs(vx) > PERFORMER.balance.speedLimit then
          topple(p, vx)
        elseif distance(p.x, p.y, b.x, b.y - b.r - p.r) > p.r then
          breakRide(p)
        elseif b.kind == 'performer' and b.dizzyTime > 0 then
          topple(p, vx)
        end
      end
    end
    updateRiders()
    updateTrumpets(dt)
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
          h.leaveTimer = STAGEHAND.leaveTime
          print('[circus] stagehand ' .. h.side .. ' leaves')
        end
      end
    end

    if allowSpawn == false then return end
    stagehandTimer = stagehandTimer - dt
    if stagehandTimer <= 0 then
      if spawnStagehand() then
        stagehandTimer = STAGEHAND.spawnMin
          + love.math.random() * (STAGEHAND.spawnMax - STAGEHAND.spawnMin)
      else
        stagehandTimer = STAGEHAND.retry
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
    local r = TUTORIAL.spotRadius
    local lo, hi
    if p.x < W / 2 then
      lo = math.max(PLAY.x1 + r + TUTORIAL.xMargin, W * TUTORIAL.nearMin)
      hi = math.min(PLAY.x2 - r - TUTORIAL.xMargin, W * TUTORIAL.nearMax)
    else
      lo = math.max(PLAY.x1 + r + TUTORIAL.xMargin, W * TUTORIAL.farMin)
      hi = math.min(PLAY.x2 - r - TUTORIAL.xMargin, W * TUTORIAL.farMax)
    end
    tutorialSpot = {
      phase = 'warn', t = 0,
      warn = TUTORIAL.warn, onDuration = SPOT.onDuration,
      fadeDuration = SPOT.fadeDuration,
      x = love.math.random(lo, hi), y = FLOOR_Y - TUTORIAL.spotYOffset,
      r = r, high = false,
      lights = newHintLights(), tutorial = true,
      freezeAfter = TUTORIAL.freezeAt, frozen = false,
    }
    print(string.format('[circus] tutorial spot at %d,%d r=%d',
      tutorialSpot.x, tutorialSpot.y, r))
  end

  local function updateTutorialSpot(dt)
    local p = tutorialPerformer()
    local inside = p ~= nil
      and circleHit(p, tutorialSpot.x, tutorialSpot.y, tutorialSpot.r)
    local ready = inside and p and not p.held
    tutorial.inside = inside
    tutorial.frozen = not ready and tutorialSpot.t >= tutorialSpot.freezeAfter
    tutorialSpot.frozen = tutorial.frozen
    tutorialSpot.inside = inside
    if not tutorial.frozen then tutorialSpot.t = tutorialSpot.t + dt end
    if tutorialSpot.t < tutorialSpot.warn then return end

    if inside then
      score = score + 1
      addFloat('+1', p.x, p.y - 52, C.gold, 30)
    end
    tutorialSpot.phase = 'on'
    tutorialSpot.t = 0
    tutorialSpot.frozen = false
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
        if tutorial.t >= TUTORIAL.wait then
          spawnTutorialSpot(p)
          tutorial.phase = 'warn'
          tutorial.t = 0
        end
      end
    elseif tutorial.phase == 'warn' then
      updateTutorialSpot(dt)
    elseif tutorial.phase == 'result' then
      tutorial.t = tutorial.t + dt
      if tutorialSpot.phase == 'on' then
        tutorialSpot.t = tutorialSpot.t + dt
        if tutorialSpot.t >= tutorialSpot.onDuration then
          tutorialSpot.phase = 'fade'
          tutorialSpot.t = 0
        end
      elseif tutorialSpot.phase == 'fade' then
        tutorialSpot.t = math.min(tutorialSpot.fadeDuration, tutorialSpot.t + dt)
      end
      if tutorial.t >= TUTORIAL.resultDelay then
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
      showTime = showTime + dt
      updateStagehands(dt)
      updateSpots(dt)
      updateRequests(dt)
    end
  end

  ---------------------------------------------------------------------------
  -- Drawing

  local function drawBackground()
    love.graphics.clear(0.045, 0.045, 0.05)
    love.graphics.setColor(1, 1, 1, 1)
    draw.img(BG.sequence[bgIndex], W / 2, H / 2, W, H)
    draw.img('frame', W / 2, H / 2, W, H)
    draw.img('overlay', W / 2, H / 2, W, H)
  end

  local function drawTrumpetAt(x, y, w, h, angle)
    love.graphics.push()
    love.graphics.translate(x, y)
    love.graphics.rotate(angle or 0)
    local hw, hh = w / 2, h / 2

    -- Mouthpiece and lead pipe.
    love.graphics.setColor(0.80, 0.62, 0.18, 1)
    love.graphics.rectangle('fill', -hw, -h * 0.12, w * 0.22, h * 0.24, 2)

    -- Main tube.
    love.graphics.setColor(0.92, 0.72, 0.24, 1)
    love.graphics.rectangle('fill', -hw + w * 0.18, -h * 0.18,
      w * 0.64, h * 0.36, h * 0.18)

    -- Flared bell.
    love.graphics.setColor(1.0, 0.84, 0.34, 1)
    love.graphics.polygon('fill',
      hw - w * 0.18, -h * 0.22,
      hw + 2, -h * 0.50,
      hw + 2, h * 0.50,
      hw - w * 0.18, h * 0.22)

    -- Three valves.
    love.graphics.setColor(0.98, 0.82, 0.30, 1)
    love.graphics.rectangle('fill', -w * 0.10, -h * 0.52, w * 0.08, h * 0.34, 1)
    love.graphics.rectangle('fill', -w * 0.01, -h * 0.52, w * 0.08, h * 0.34, 1)
    love.graphics.rectangle('fill', w * 0.08, -h * 0.52, w * 0.08, h * 0.34, 1)

    love.graphics.setColor(0.30, 0.20, 0.05, 1)
    love.graphics.setLineWidth(1.5)
    love.graphics.rectangle('line', -hw + w * 0.18, -h * 0.18,
      w * 0.64, h * 0.36, h * 0.18)
    love.graphics.polygon('line',
      hw - w * 0.18, -h * 0.22,
      hw + 2, -h * 0.50,
      hw + 2, h * 0.50,
      hw - w * 0.18, h * 0.22)
    love.graphics.pop()
  end

  local function drawTrumpet(o)
    drawTrumpetAt(o.x, o.y, o.w, o.h, o.angle)
  end

  local function drawMiniTrumpet(x, y, scale, angle)
    drawTrumpetAt(x, y, KINDS.trumpet.w * scale, KINDS.trumpet.h * scale, angle)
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

    if o.trumpet and not o.held then
      drawMiniTrumpet(px + TRUMPET.carryX, y + TRUMPET.carryY,
        TRUMPET.carryScale, -0.08)
    end

    if dizzy then
      love.graphics.setColor(1, 0.85, 0.3, 1)
      for i = 1, 3 do
        local a = now * 4 + i * 2.09
        love.graphics.circle('fill',
          px + math.cos(a) * 19, y - 42 + math.sin(a) * 4, 2.5)
      end
    elseif o.fatigueTime > 0 then
      printCentered('TIRED', 14, x, y - 55, C.blue)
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
    elseif o.kind == 'trumpet' then
      drawTrumpet(o)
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

  local function drawHintSpots(s)
    -- Pale, bigger versions of the spot; they merge into it at the end.
    local remain = s.warn - s.t
    local e = clamp((HINT.merge - remain) / HINT.merge, 0, 1)
    e = e * e * (3 - 2 * e)
    local count = remain > HINT.join and 3 or 4

    -- Centre only the main trio; the fourth light moves independently.
    local sumX, sumY = 0, 0
    for i, h in ipairs(s.lights) do
      local phase = h.angle + s.t * h.spin
      local track = h.tilt + s.t * h.drift
      local tc, ts = math.cos(track), math.sin(track)
      local ox = math.cos(phase) * h.rx
      local oy = math.sin(phase) * h.ry
      local sx = ox + oy * h.skew
      h.x = s.x + sx * tc - oy * ts
      h.y = s.y + sx * ts + oy * tc
      -- The fourth light fades in as it joins.
      h.a = i == 4 and clamp((HINT.join - remain) / 0.3, 0, 1) or 1
      if i <= 3 then
        sumX = sumX + h.x
        sumY = sumY + h.y
      end
    end
    local shiftX = sumX / 3 - s.x
    local shiftY = sumY / 3 - s.y

    local filter = SPOT.filter
    love.graphics.setBlendMode('alpha')
    for i = 1, count do
      local h = s.lights[i]
      local x = h.x - shiftX
      local y = h.y - shiftY
      local r = s.r * h.scale
      x = x + (s.x - x) * e
      y = y + (s.y - y) * e
      r = r + (s.r - r) * e

      love.graphics.setColor(filter[1], filter[2], filter[3], 0.07 * h.a)
      love.graphics.circle('fill', x, y, r)
    end
  end

  local function drawSpot(s)
    if s == nil then return end
    -- No visual difference between normal and high spots for now.
    local light = SPOT.light
    local x, y, r = s.x, s.y, s.r

    if s.phase == 'warn' then
      drawHintSpots(s)
      if s.tutorial then
        love.graphics.setColor(light[1], light[2], light[3], 0.9)
        love.graphics.setLineWidth(2)
        dashedCircle(x, y, r, 30, 0.55)
        if s.frozen then
          local hint = s.inside and 'RELEASE IN THE LIGHT' or 'DRAG INTO THE LIGHT'
          printCentered(hint, 16, x, y - r - 20, light)
        end
      end
    else
      local a
      if s.phase == 'on' then
        a = math.min(1, s.t / 0.10) * math.min(1, (s.onDuration - s.t) / 0.16)
      else
        a = math.max(0, 1 - s.t / s.fadeDuration)
      end
      local filter = SPOT.filter
      love.graphics.setBlendMode('alpha')
      love.graphics.setColor(filter[1], filter[2], filter[3],
        SPOT.filterConeAlpha * a)
      love.graphics.polygon('fill', x - 22, STAGE.y, x + 22, STAGE.y,
        x + r, y, x - r, y)
      love.graphics.setColor(filter[1], filter[2], filter[3],
        SPOT.filterCircleAlpha * a)
      love.graphics.circle('fill', x, y, r)
      love.graphics.setColor(filter[1], filter[2], filter[3],
        SPOT.filterCoreAlpha * a)
      love.graphics.circle('fill', x, y, r * 0.6)
      love.graphics.setColor(light[1], light[2], light[3], 0.95 * a)
      love.graphics.setLineWidth(3)
      love.graphics.circle('line', x, y, r)
    end
  end

  local function drawSpots()
    for i = 1, #spots do drawSpot(spots[i]) end
    if tutorialSpot then drawSpot(tutorialSpot) end
  end

  ---------------------------------------------------------------------------
  -- Stagehands

  local function drawStagehand(h)
    local x, y = staffPose(h)
    local offering = h.prop ~= nil and not h.carrying
    local sprite = offering and 'staff-bubble' or 'staff-rest'

    love.graphics.setColor(1, 1, 1, 1)
    if h.side == 'right' then
      draw.img(sprite, x, y, STAFF_W, STAFF_H, 1, 1)
    else
      draw.img(sprite, x, y, -STAFF_W, STAFF_H, 1, 1)
    end
    if not offering then return end

    local bx, by = bubbleCenter(h)
    love.graphics.push()
    love.graphics.translate(bx, by + 10)
    love.graphics.scale(STAGEHAND.previewScale)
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
    love.graphics.print('DRAG', bx - 17, by + 62)
    if not h.tutorial then
      local remain = math.max(0, math.ceil(h.life - h.age))
      love.graphics.setFont(font(15))
      love.graphics.print(string.format('%ds', remain), bx - 12, by - 80)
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
      drawHintHand(bx, by + 10, TUTORIAL.drop.x, TUTORIAL.drop.y, 1.7)
    elseif tutorial.phase == 'warn' and tutorial.frozen and not tutorial.inside then
      local p = tutorialPerformer()
      if p and tutorialSpot then
        drawHintHand(p.x, p.y - 20, tutorialSpot.x, tutorialSpot.y, 1.4)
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
    for i = 1, EGG_MAX do
      local ex = W - 40 - (EGG_MAX - i) * 30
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
      printCentered('EACH LIT CLUTTER ITEM ADDS ONE EGG - '
        .. EGG_MAX .. ' ENDS THE SHOW', 15,
        W / 2, H * 0.67, C.white, 0.60)
      printCentered('AUDIENCE WISHES APPEAR BELOW - '
        .. REQUEST.max .. ' WAITING ADD AN EGG', 15,
        W / 2, H * 0.715, C.white, 0.60)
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
    printCentered(EGG_MAX .. ' ROTTEN EGGS', 17, W / 2, py + 258, C.egg, 0.9 * a)
    if overTimer > 0.55 then
      love.graphics.setColor(0.93, 0.93, 0.93, 1)
      confirmBtn:draw()
    end
  end

  local function drawMiniPerformer(x, y, scale, outfit)
    outfit = outfit or OUTFITS[1]
    love.graphics.push()
    love.graphics.translate(x, y)
    love.graphics.scale(scale)
    drawPerformer({ x = 0, y = 0, r = 24, outfit = outfit,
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

  local function drawMiniCrate(x, y, scale, big)
    local size = big and 124 or 62
    love.graphics.push()
    love.graphics.translate(x, y)
    love.graphics.scale(scale)
    drawCrate({ x = 0, y = 0, w = size, h = size, angle = 0 })
    love.graphics.pop()
  end

  local function drawRequestIcon(r, x, y)
    love.graphics.push()
    love.graphics.translate(x, y)

    -- A warm halo makes uncolored wishes read as "perform here". Any wish
    -- that names an actor color stays circle-free.
    if r.colorIndex == nil then
      love.graphics.setColor(1, 0.90, 0.55, 0.14)
      love.graphics.circle('fill', 0, 2, 23)
      love.graphics.setColor(1, 0.95, 0.75, 0.20)
      love.graphics.circle('fill', 0, 2, 14)
    end

    -- Uncolored wishes use black actors; a requested color tints one actor.
    local accent = r.colorIndex and OUTFITS[r.colorIndex] or REQUEST.blackOutfit

    if r.kind == 'color' then
      drawMiniPerformer(0, 6, 0.60, accent)
    elseif r.kind == 'ball' then
      drawMiniBall(0, 16, 0.40)
      drawMiniPerformer(0, -6, 0.45, accent)
    elseif r.kind == 'high' then
      drawMiniCrate(0, 16, 0.29, true)
      drawMiniPerformer(0, -13, 0.44, accent)
      love.graphics.setColor(1, 0.82, 0.32, 0.95)
      love.graphics.setLineWidth(2.5)
      love.graphics.line(-19, 6, -19, -5)
      love.graphics.line(-19, -5, -24, 1)
      love.graphics.line(-19, -5, -14, 1)
    elseif r.kind == 'higher' then
      drawMiniCrate(0, 20, 0.18, true)
      drawMiniCrate(0, -2.32, 0.18, true)
      drawMiniPerformer(0, -21, 0.27, accent)
      love.graphics.setColor(1, 0.82, 0.32, 0.95)
      love.graphics.setLineWidth(2.5)
      love.graphics.line(-19, 9, -19, -3)
      love.graphics.line(-19, -3, -24, 3)
      love.graphics.line(-19, -3, -14, 3)
    elseif r.kind == 'duo' then
      drawMiniPerformer(-12, 8, 0.46, accent)
      drawMiniPerformer(12, 8, 0.46, REQUEST.blackOutfit)
    elseif r.kind == 'stack2' then
      drawMiniPerformer(0, 11, 0.45, REQUEST.blackOutfit)
      drawMiniPerformer(0, -11, 0.45, accent)
    elseif r.kind == 'stack3' then
      drawMiniPerformer(0, 16, 0.34, REQUEST.blackOutfit)
      drawMiniPerformer(0, 0, 0.34, REQUEST.blackOutfit)
      drawMiniPerformer(0, -16, 0.34, accent)
    end

    if r.alsoTrumpet then
      drawMiniTrumpet(27, 18, 0.34, -0.12)
    end

    love.graphics.pop()
  end

  local function drawRequestBubbles()
    for i = 1, #requests do
      local r = requests[i]
      local bx, by = requestCenter(r)
      local scale = 1
      if r.leaving then
        local p = 1 - math.max(0, r.leaveTimer) / REQUEST.fadeOut
        scale = 1 - p * p
      elseif r.age < REQUEST.spawnIn then
        local t = math.min(1, r.age / REQUEST.spawnIn)
        local e = 1 - (1 - t) ^ 3
        scale = 0.62 + 0.38 * e
      end
      if scale < 0.01 then scale = 0.01 end

      love.graphics.push()
      love.graphics.translate(bx, by)
      love.graphics.scale(scale)

      -- Three shrinking thought-trail dots, tucked inside the stage apron.
      local dots = { { -24, 38, 5.2 }, { -31, 46, 3.9 }, { -36, 52.5, 2.7 } }
      for k = 1, #dots do
        local d = dots[k]
        love.graphics.setColor(0.95, 0.95, 0.92, 1)
        love.graphics.circle('fill', d[1], d[2], d[3])
        love.graphics.setColor(0.08, 0.08, 0.09, 1)
        love.graphics.setLineWidth(2)
        love.graphics.circle('line', d[1], d[2], d[3])
      end

      -- Scalloped cloud instead of the stagehands' square speech bubble.
      local pts = {}
      local n = 64
      for k = 0, n - 1 do
        local a = k / n * math.pi * 2
        local bump = 1 + 0.055 * math.sin(a * 7 + 0.4)
        pts[#pts + 1] = math.cos(a) * REQUEST.rx * bump
        pts[#pts + 1] = math.sin(a) * REQUEST.ry * bump
      end
      love.graphics.setColor(0.96, 0.95, 0.91, 1)
      love.graphics.polygon('fill', pts)
      love.graphics.setColor(0.08, 0.08, 0.09, 1)
      love.graphics.setLineWidth(2)
      love.graphics.polygon('line', pts)

      drawRequestIcon(r, 0, 1)

      love.graphics.pop()
    end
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
        if distance(x, y, bx, by + 10) <= STAGEHAND.bubbleReach then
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
    eggShake = math.max(0, eggShake - STEP * CFG.eggs.shakeRecovery)
    updateFloats(STEP)
    if state ~= 'title' then updateBackground(STEP) end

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
    drawSpots()
    for i = 1, #stagehands do drawStagehand(stagehands[i]) end
    drawRequestBubbles()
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
