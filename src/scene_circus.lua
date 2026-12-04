-- Circus spotlight: a small arranging-under-pressure game.
-- Stage viewed from the audience; drag props while the stage is dark, then
-- make sure the right things are under the spotlight when it fires.

local draw = require 'utils/draw'
local button = require 'utils/button'
local CFG = require 'circus_config'
local Pause = require 'circus_pause'
local BOUNDS = require 'circus_bounds'
local director = require 'base/director'

-- Performers about to become a rotten egg are drawn as a hard black-and-white
-- silhouette until their egg hits the wall.
local EGG_SHADER = love.graphics.newShader([[
  vec4 effect(vec4 color, Image tex, vec2 tc, vec2 sc) {
    vec4 c = Texel(tex, tc);
    number v = step(0.45, dot(c.rgb, vec3(0.299, 0.587, 0.114)));
    return vec4(v, v, v, c.a) * color;
  }
]])

local STEP = 1 / 240

local STAGE = CFG.stage
local FLOOR_Y = CFG.floorY
local PLAY = CFG.play
local PHYSICS = CFG.physics
local GRAVITY = PHYSICS.gravity
local SCALE = CFG.scale or {}
local OUTFIT_COUNT = CFG.performer.outfits
local C = CFG.colors
local DRAG = CFG.drag
local PERFORMER = CFG.performer
local PERFORMER_ART = PERFORMER.art
local STRONGMAN_ART = PERFORMER.strongman.art
local STAGEHAND = CFG.stagehand
local TUTORIAL = CFG.tutorial
local SPOT = CFG.spotlight
local HINT = SPOT.hint
local REQUEST = CFG.request
local EGG = CFG.eggs
local EGG_MAX = EGG.max
local BG = CFG.background
local COVER = BG.cover
local TRUMPET = CFG.trumpet
local OPENING = CFG.opening
local CURSOR = CFG.cursor
local TAU = math.pi * 2

-- UI art layout ------------------------------------------------------------
local SCOREBOARD = {
  art = 'scoreboard', x = 0, y = 0,
  scoreX = 242, scoreY = 109, scoreSize = 42,
}
local HUD = {
  -- Sit clear of the tent frame at the top of the screen.
  eggY = 74,
  slideTime = 0.55,
  slideDist = 240,
}
local RULES = {
  art = 'scoring', h = 720, y = 360,
  button = 'start', buttonY = 584, buttonScale = 2 / 3,
  -- The poster drops in from the top; dismissing it fades through black.
  -- fadeTime is the whole out-and-back trip.
  slideTime = 0.5, dim = 0.72, dimIn = 0.3, fadeTime = 0.5,
}
local RESULT = {
  art = 'result', h = 600, top = 0, slideTime = 0.5,
  scoreSize = 56, scoreFrac = 283 / 851,
  button = 'confirm', buttonY = 640, buttonScale = 2 / 3,
}

-- The guided first show is on by default for each session. Set
-- CIRCUS_SKIP_TUTORIAL to any non-empty value to jump straight into the show.
local tutorialSeen = (os.getenv('CIRCUS_SKIP_TUTORIAL') or '') ~= ''

-- Per-entity scale. A kind definition is copied with every length multiplied
-- by its scale, so fixtures, joint anchors and offsets all grow together; the
-- density is untouched, so mass follows the scaled collider area (s²).
local function entityScale(kind)
  return SCALE[kind] or 1
end

local function scaledKind(base, s)
  if s == 1 then return base end
  local def = {}
  for key, value in pairs(base) do def[key] = value end
  for _, key in ipairs({ 'r', 'w', 'h', 'pivotX', 'pivotY',
      'anchorX', 'anchorY', 'centerX', 'centerY' }) do
    if def[key] ~= nil then def[key] = def[key] * s end
  end
  if def.parts then
    local parts = {}
    for i = 1, #def.parts do
      local part = def.parts[i]
      parts[i] = {
        x = part.x * s, y = part.y * s,
        w = part.w * s, h = part.h * s, angle = part.angle,
      }
    end
    def.parts = parts
  end
  return def
end

local KINDS = {}
for kind, base in pairs(CFG.kinds) do
  KINDS[kind] = scaledKind(base, entityScale(kind))
end

-- "Big-crate height" wishes follow that crate's configured scale.
local HIGH_HEIGHT = REQUEST.highHeight * entityScale('bigcrate')
local HIGHER_HEIGHT = REQUEST.higherHeight * entityScale('bigcrate')

-- Exhausted performers are drawn lying or slumped, so the standing circle no
-- longer matches the art. Build a collider from the drawing itself: carve the
-- opaque silhouette into a few horizontal bands and cache the parts in sprite
-- pixels relative to the drawing's bottom centre. The scene scales them to the
-- body whenever the pose changes.
local poseColliderCache = {}
local function poseColliderParts(art, bands)
  bands = bands or PERFORMER.tiredCollider.bands
  local cacheKey = art .. ':' .. bands
  local cached = poseColliderCache[cacheKey]
  if cached then return cached end
  local settings = PERFORMER.tiredCollider
  local data = draw.data(art)
  local w, h = data:getWidth(), data:getHeight()
  local rowMinX, rowMaxX = {}, {}
  local minY, maxY
  for y = 0, h - 1 do
    local minX, maxX
    for x = 0, w - 1 do
      local _, _, _, a = data:getPixel(x, y)
      if a > settings.alphaThreshold then
        if minX == nil or x < minX then minX = x end
        if maxX == nil or x > maxX then maxX = x end
      end
    end
    if minX then
      rowMinX[y], rowMaxX[y] = minX, maxX
      if minY == nil then minY = y end
      maxY = y
    end
  end
  local parts = {}
  if minY then
    local span = maxY - minY + 1
    for b = 0, bands - 1 do
      local y0 = minY + math.floor(span * b / bands)
      local y1 = minY + math.floor(span * (b + 1) / bands) - 1
      local minX, maxX
      for y = y0, y1 do
        if rowMinX[y] then
          if minX == nil or rowMinX[y] < minX then minX = rowMinX[y] end
          if maxX == nil or rowMaxX[y] > maxX then maxX = rowMaxX[y] end
        end
      end
      if minX then
        local left, right = minX, maxX + 1
        local top, bottom = y0, y1 + 1
        parts[#parts + 1] = {
          x = (left + right) / 2 - w / 2,
          y = (top + bottom) / 2 - h,
          w = right - left,
          h = bottom - top,
        }
      end
    end
  end
  poseColliderCache[cacheKey] = parts
  return parts
end

-- Every drawing that shows a collapsed performer gets its own fitted collider.
-- The strongman's dizzy drawing is the same tied-up art, so that pose shares
-- the tired collider too.
local COLLAPSED_ART = {}
for outfit = 1, OUTFIT_COUNT do
  COLLAPSED_ART[string.format(PERFORMER_ART.poses.tired1, outfit)] = true
  COLLAPSED_ART[string.format(PERFORMER_ART.poses.tired2, outfit)] = true
end
COLLAPSED_ART[STRONGMAN_ART.poses.tired1] = true

local function addFixture(o, shape)
  local def = o.def or KINDS[o.kind]
  local f = love.physics.newFixture(o.body, shape, def.density)
  f:setUserData(o)
  f:setFriction(def.friction)
  f:setRestitution(def.restitution)
  return f
end

local function addStrongmanBody(o, scale)
  local parts = poseColliderParts(STRONGMAN_ART.poses.ord,
    PERFORMER.strongman.bodyBands)
  for i = 1, #parts do
    local part = parts[i]
    local shape = love.physics.newRectangleShape(
      part.x * scale, o.r + part.y * scale,
      part.w * scale, part.h * scale)
    o.fixtures[#o.fixtures + 1] = addFixture(o, shape)
  end
end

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

local function randomRange(lo, hi)
  return lo + love.math.random() * (hi - lo)
end

local STRONGMAN_IMMUNE = PERFORMER.strongman.immuneToDizzy ~= false

local function dizzyImmune(o)
  return o.strongman and STRONGMAN_IMMUNE
end

local function isDizzy(o)
  if o.held then return true end
  return not dizzyImmune(o) and (o.awaitingLanding or o.dizzyTime > 0)
end

local function isTired(o)
  return (o.fatigueTime or 0) > 0
end

-- Fatigue only blocks mounting once the perform animation is over and the
-- tired pose is actually showing. During the 1.2 s pose the performer can still
-- climb or carry a rider.
local function isTiredForMount(o)
  return isTired(o) and (o.performTime or 0) <= 0
end

local function canPerform(o)
  return o.fatigueTime == 0 and not isDizzy(o)
end

-- Pick the drawing that matches what the performer is doing right now.
local function performerPose(o)
  if o.held then
    return o.dragPose == 2 and 'dragLower' or 'dragUpper'
  end
  if not dizzyImmune(o)
    and (o.awaitingLanding or o.dizzyTime > 0) then return 'dizzy' end
  if (o.performTime or 0) > 0 then return 'perform' end
  if (o.fatigueTime or 0) > 0 then
    return o.tiredPose == 2 and 'tired2' or 'tired1'
  end
  return 'ord'
end

return function ()
  local s = {}
  -- Session clock and pause overlay live on the scene table to stay inside
  -- Lua's 200-local limit for this factory.
  s.sessionTime = 0
  -- Collision and light placement follow the tent silhouette; circus_bounds
  -- scans the backdrop once and caches the fitted trapezoid.
  local W, H = W, H
  local pointer = { x = W / 2, y = H / 2 }
  love.mouse.setVisible(false)
  local font = _G['global_font']
  local ART_SX = W / STAGEHAND.art.canvas
  local ART_SY = H * BG.stretchY / STAGEHAND.art.canvasH
  local BG_H = H * BG.stretchY
  local COVER_SCALE = W / 1920
  local STAFF_W = STAGEHAND.art.width * ART_SX
  local STAFF_H = STAGEHAND.art.height * ART_SY
  local PERFORMER_DRAW_SCALE = entityScale('performer')
  -- On-screen height of the drawn performer, used by the sprite scale and by
  -- the enlarged click area around the drawing.
  local PERFORMER_ART_H = PERFORMER_ART.height * PERFORMER_DRAW_SCALE
  local PERFORMER_ART_SCALE = PERFORMER_ART_H
    / select(2, draw.get(string.format(PERFORMER_ART.poses.ord, 1)):getDimensions())
  local TRUMPET_ART = PERFORMER_ART.trumpet
  local TRUMPET_ART_SCALE = PERFORMER_ART_H * TRUMPET_ART.scale
    / select(2, draw.get(string.format(TRUMPET_ART.art, 1)):getDimensions())
  -- The strongman has his own entity scale (the drawing and collider use it).
  local STRONGMAN_DRAW_SCALE = entityScale('strongman')
  local STRONGMAN_ART_H = STRONGMAN_ART.height * STRONGMAN_DRAW_SCALE
  local STRONGMAN_ORD_W, STRONGMAN_ORD_H
    = draw.get(STRONGMAN_ART.poses.ord):getDimensions()
  local STRONGMAN_ART_SCALE = STRONGMAN_ART_H / STRONGMAN_ORD_H
  local STRONGMAN_ART_W = STRONGMAN_ORD_W * STRONGMAN_ART_SCALE
  local STRONGMAN_TRUMPET = STRONGMAN_ART.trumpet
  local STRONGMAN_TRUMPET_SCALE = STRONGMAN_ART_H * STRONGMAN_TRUMPET.scale
    / select(2, draw.get(STRONGMAN_TRUMPET.art):getDimensions())

  -- Fit the collapsed silhouettes now so the first exhausted performer does
  -- not cause a hitch.
  for art in pairs(COLLAPSED_ART) do poseColliderParts(art) end
  poseColliderParts(STRONGMAN_ART.poses.ord, PERFORMER.strongman.bodyBands)

  -- The strongman's standing drawing is much wider and taller than a circle,
  -- so props would otherwise overlap his chest and arms; his body is built
  -- from the drawn silhouette instead (see addStrongmanBody).

  local EGG_ART_W, EGG_ART_H = draw.get(EGG.art):getDimensions()
  local EGG_DRAW_H = EGG.artHeight
  local EGG_DRAW_W = EGG_ART_W * EGG_DRAW_H / EGG_ART_H
  local HUD_EGG_H = 28
  local HUD_EGG_W = EGG_ART_W * HUD_EGG_H / EGG_ART_H

  local function artWidthAtHeight(name, height)
    local iw, ih = draw.get(name):getDimensions()
    return iw * height / ih
  end
  local RULES_W = artWidthAtHeight(RULES.art, RULES.h)
  local RESULT_W = artWidthAtHeight(RESULT.art, RESULT.h)

  local resetToTitle

  local state = 'title'
  local now = 0
  local score = 0
  local eggs = 0
  local eggShake = 0
  local titleRise = 2
  local hudSlide = 0
  local overTimer = 0

  local objects = {}
  local floats = {}
  local stagehands = {}
  local eggShots = {}
  local splats = {}
  local endingTimer = nil
  local dragging = nil
  local spots = {}
  -- The most recently spawned spot, kept after it resolves so the next one
  -- can sometimes re-hit a similar place.
  local lastSpot = nil
  local tutorialSpot = nil
  local tutorial = nil
  local rules = nil
  local blackFade = 0
  local blackDir = 0
  local finishTutorial
  local closeRules
  local world = nil
  local floorFixture
  local showTime = 0
  local spotSpawnTimer = 0
  local stagehandTimer = 0
  local performerCount = 0
  local requests = {}
  local requestTimer = 0
  local requestSerial = 0
  local unmetPending = nil

  -- The pause overlay owns its own state (see circus_pause.lua); the scene
  -- only freezes while it reports blocking.

  local function rampProgress(duration)
    return clamp(showTime / duration, 0, 1)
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

  local confirmBtn = button(draw.get(RESULT.button), function ()
    resetToTitle()
  end)
  confirmBtn.x = W / 2
  confirmBtn.y = RESULT.buttonY
  confirmBtn.s = RESULT.buttonScale
  confirmBtn.enabled = false

  local closeBtn = button(draw.get(RULES.button), function ()
    if closeRules then closeRules() end
  end)
  closeBtn.x = W / 2
  closeBtn.y = RULES.buttonY
  closeBtn.s = RULES.buttonScale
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
    local def = o.def or KINDS[o.kind]
    o.body = love.physics.newBody(world, o.x, o.y, def.static and 'static' or 'dynamic')
    o.body:setActive(active)
    if not def.static then
      -- Fast drags need continuous collision checks against other dynamic bodies.
      o.body:setBullet(true)
      -- Keep stacks active when the player moves a supporting prop.
      o.body:setSleepingAllowed(false)
    end

    local shapes = {}
    if o.strongman and o.shape == 'circle' then
      -- Built from the drawing below, not from the generic circle.
    elseif o.shape == 'compound' then
      for i = 1, #def.parts do
        local p = def.parts[i]
        shapes[i] = love.physics.newRectangleShape(
          p.x, p.y, p.w, p.h, p.angle or 0)
      end
    elseif o.shape == 'circle' then
      shapes[1] = love.physics.newCircleShape(o.r)
    else
      shapes[1] = love.physics.newRectangleShape(o.w, o.h)
    end

    o.fixtures = {}
    if o.strongman and o.shape == 'circle' then
      addStrongmanBody(o, STRONGMAN_ART_SCALE)
      o.colliderArt = 'strongman-ord'
    else
      for i = 1, #shapes do
        o.fixtures[i] = addFixture(o, shapes[i])
      end
    end
    o.fixture = o.fixtures[1]
    o.body:setLinearDamping(def.linearDamping)
    if def.angularDamping then o.body:setAngularDamping(def.angularDamping) end
    if def.centerX then
      -- A seesaw board balances on its bolt even though the hole in the art
      -- is not at the image centre.
      local _, _, mass, inertia = o.body:getMassData()
      o.body:setMassData(def.centerX, def.centerY, mass, inertia)
    end
  end

  -- A performer's collider follows the pose drawing. The regular troupe uses
  -- the round standing body; the strongman's standing and collapsed poses use
  -- the fitted silhouette so props rest against the drawn edges.
  local function setPerformerCollider(o, pose)
    local artSet = o.strongman and STRONGMAN_ART or PERFORMER_ART
    local poseArt = artSet.poses[pose]
    local art = poseArt
    if art and not o.strongman then
      art = string.format(art, o.outfitIndex or 1)
    end
    if not COLLAPSED_ART[art] then art = nil end
    -- The strongman's standing body uses the silhouette; track that key so the
    -- collider is rebuilt when he is dragged, performs, or goes tired.
    local standing = o.strongman and pose == 'ord'
    local key = art or (standing and 'strongman-ord')
    if key == o.colliderArt then return end
    for i = 1, #o.fixtures do o.fixtures[i]:destroy() end
    o.fixtures = {}
    if art then
      local scale = o.strongman and STRONGMAN_ART_SCALE or PERFORMER_ART_SCALE
      for _, part in ipairs(poseColliderParts(art)) do
        local shape = love.physics.newRectangleShape(
          part.x * scale, o.r + part.y * scale,
          part.w * scale, part.h * scale)
        o.fixtures[#o.fixtures + 1] = addFixture(o, shape)
      end
    elseif standing then
      addStrongmanBody(o, STRONGMAN_ART_SCALE)
    else
      o.fixtures[1] = addFixture(o, love.physics.newCircleShape(o.r))
    end
    o.fixture = o.fixtures[1]
    o.colliderArt = key
  end

  local function ownsFixture(o, fixture)
    for i = 1, #o.fixtures do
      if o.fixtures[i] == fixture then return true end
    end
    return false
  end

  local function syncObject(o)
    o.x, o.y = o.body:getPosition()
    o.angle = o.body:getAngle()
  end

  local function touchingStage(o)
    for _, contact in ipairs(o.body:getContacts()) do
      if contact:isTouching() then
        local a, b = contact:getFixtures()
        local other = ownsFixture(o, a) and b or a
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
    p.mountCooldown = PERFORMER.mount.remountDelay
  end

  local function newObject(kind, x, y, outfitIndex)
    -- The strongman shares every performer rule; only his body and artwork
    -- differ. Keep kind == 'performer' so scoring, riding, and the trumpet
    -- work without special cases.
    local strongman = kind == 'strongman'
    if strongman then kind = 'performer' end
    local def = strongman and KINDS.strongman or KINDS[kind]
    local o = {
      kind = kind, def = def, strongman = strongman,
      x = x, y = y,
      shape = def.shape, r = def.r, w = def.w, h = def.h,
      held = false, angle = 0,
      seed = love.math.random() * math.pi * 2,
    }
    if kind == 'performer' then
      if not strongman then
        if outfitIndex then
          o.outfitIndex = outfitIndex
        else
          performerCount = performerCount + 1
          o.outfitIndex = (performerCount - 1) % OUTFIT_COUNT + 1
        end
      end
      o.fatigueTime = 0
      o.dizzyTime = 0
      o.performTime = 0
      o.performCount = 0
      o.mountCooldown = 0
      o.mountGrace = 0
      o.tiredPose = 1
      o.dragPose = 1
      o.lean = 0
    end
    return o
  end

  local function addObject(kind, x, y)
    local o = newObject(kind, x, y)
    makeBody(o, true)
    objects[#objects + 1] = o
    return o
  end

  -- The base can be dragged as a whole; the plank only follows its hinge
  -- (it is not grabbable itself).
  local function addSeesaw(x)
    local baseDef = KINDS.seesawbase
    local plankDef = KINDS.seesawplank
    local base = addObject('seesawbase', x, FLOOR_Y - baseDef.h / 2)
    local pivotX = base.x + baseDef.pivotX
    local pivotY = base.y + baseDef.pivotY
    local plank = addObject('seesawplank',
      pivotX - plankDef.anchorX, pivotY - plankDef.anchorY)
    local joint = love.physics.newRevoluteJoint(base.body, plank.body,
      pivotX, pivotY)
    joint:setLimitsEnabled(true)
    joint:setLimits(-plankDef.limit, plankDef.limit)
    -- The board overlaps the top of the stand; keep the pair from colliding
    -- with each other while both still collide with the rest of the stage.
    for i = 1, #base.fixtures do
      base.fixtures[i]:setFilterData(2, 65531, 0)
    end
    for i = 1, #plank.fixtures do
      plank.fixtures[i]:setFilterData(4, 65533, 0)
    end
    plank.seesawJoint = joint
    print(string.format('[circus] seesaw at %d', x))
  end

  -- Opening arrangement ----------------------------------------------------
  -- The actor is the only fixed piece; the rest of the opening stage is a
  -- random handful of props, some of them stacked.
  local function spawnOpening()
    local function randomKind()
      local weights = OPENING.weights
      local total = 0
      for i = 1, #weights do total = total + weights[i][2] end
      local r = love.math.random() * total
      for i = 1, #weights do
        r = r - weights[i][2]
        if r <= 0 then return weights[i][1] end
      end
      return weights[#weights][1]
    end

    -- Props must not start inside each other or the actor.
    local function spotFree(boxes, x, y, hw, hh)
      for i = 1, #boxes do
        local b = boxes[i]
        if math.abs(x - b.x) < hw + b.hw + OPENING.gap
          and math.abs(y - b.y) < hh + b.hh + OPENING.gap then
          return false
        end
      end
      return true
    end

    local actor = addObject('performer', OPENING.performerX, FLOOR_Y - 24)
    local boxes = {
      { x = actor.x, y = actor.y, hw = actor.r, hh = actor.r },
    }
    local bases = {}
    local kinds = {}
    for _ = 1, love.math.random(OPENING.minProps, OPENING.maxProps) do
      local kind = randomKind()
      if kind == 'seesaw' then
        local hw, hh = KINDS.seesawplank.w / 2 + 2, 40
        for _ = 1, OPENING.tries do
          local x = randomRange(PLAY.x1 + hw + OPENING.gap,
            PLAY.x2 - hw - OPENING.gap)
          local y = FLOOR_Y - hh
          if spotFree(boxes, x, y, hw, hh) then
            addSeesaw(x)
            boxes[#boxes + 1] = { x = x, y = y, hw = hw, hh = hh }
            kinds[#kinds + 1] = kind
            break
          end
        end
      else
        local o = newObject(kind, 0, 0)
        local hw, hh = o.r or o.w / 2, o.r or o.h / 2
        for _ = 1, OPENING.tries do
          local base
          if love.math.random() < OPENING.stackChance then
            local wide = {}
            for i = 1, #bases do
              if bases[i].hw >= hw then wide[#wide + 1] = bases[i] end
            end
            if #wide > 0 then base = wide[love.math.random(1, #wide)] end
          end
          local x, y
          if base then
            x = base.x + randomRange(-OPENING.stackOffset, OPENING.stackOffset)
            y = base.y - base.hh - hh - OPENING.gap
          else
            x = randomRange(PLAY.x1 + hw + OPENING.gap,
              PLAY.x2 - hw - OPENING.gap)
            y = FLOOR_Y - hh - OPENING.gap
          end
          x = clamp(x, PLAY.x1 + hw + OPENING.gap,
            PLAY.x2 - hw - OPENING.gap)
          if y - hh >= PLAY.y1 and spotFree(boxes, x, y, hw, hh) then
            o.x, o.y = x, y
            makeBody(o, true)
            objects[#objects + 1] = o
            local box = { x = x, y = y, hw = hw, hh = hh }
            boxes[#boxes + 1] = box
            -- Balls roll away and trumpets are too small to build on.
            if kind ~= 'ball' and kind ~= 'trumpet' then
              bases[#bases + 1] = box
            end
            kinds[#kinds + 1] = kind
            break
          end
        end
      end
    end
    print('[circus] opening: actor + ' .. table.concat(kinds, ', '))
  end

  local function attachDragJoint(x, y)
    local o = dragging.obj
    local body = o.body
    if o.kind == 'performer' then body:setFixedRotation(true) end
    if o.shape ~= 'circle' then
      dragging.angularDamping = body:getAngularDamping()
      body:setAngularDamping(dragging.angularDamping + DRAG.angularDamping)
    end
    local joint = love.physics.newMouseJoint(body, x, y)
    joint:setFrequency(DRAG.jointFrequency)
    joint:setDampingRatio(DRAG.jointDamping)
    -- A fixed force budget: heavy bodies accelerate less and feel heavier.
    joint:setMaxForce(DRAG.maxForce)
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
        -- A heavy strongman is not dazed by being set down in the air.
        o.awaitingLanding = not dizzyImmune(o) and not touchingStage(o)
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
    local enterP = clamp(h.age / STAGEHAND.enterTime, 0, 1)
    enterP = 1 - (1 - enterP) ^ 2
    local leaveP = h.leaving and (1 - h.leaveTimer / STAGEHAND.leaveTime) or 0
    local artX = h.side == 'right' and STAGEHAND.art.rightX
      or STAGEHAND.art.canvas - STAGEHAND.art.rightX
    local off = (1 - enterP) * STAGEHAND.enterSlide
      + leaveP * STAGEHAND.leaveSlide
    return artX * ART_SX + outDir * off,
      STAGEHAND.art.bottomY * ART_SY, outDir
  end

  -- The speech bubble is baked into the staff-bubble sprite; keep clicks on it.
  local function bubbleCenter(h)
    local x, y = staffPose(h)
    local offX = STAGEHAND.art.bubbleX * ART_SX
    local offY = STAGEHAND.art.bubbleY * ART_SY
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
    o.dragPose = 1
    dragging = { obj = o, offer = h }
    print(string.format('[circus] taking %s from %s bubble', kind, h.side))
  end

  local function placeOffer(x, y)
    local o, h = dragging.obj, dragging.offer
    o.x, o.y = x, y
    local hw, hh = o.r or o.w / 2, o.r or o.h / 2
    if not BOUNDS.fits(x, y, hw, hh) then return end

    -- Test the inactive preview before it becomes a permanent stage fixture.
    o.body:setPosition(x, y)
    local clear = true
    world:queryBoundingBox(x - hw, y - hh, x + hw, y + hh, function (fixture)
      for i = 1, #o.fixtures do
        if love.physics.getDistance(o.fixtures[i], fixture) <= 0 then
          clear = false
          return false
        end
      end
      return true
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
    -- Offsets follow the performer's body scale, so the instrument lands beside
    -- a scaled-up performer rather than inside them.
    local pScale = p.strongman and STRONGMAN_DRAW_SCALE or PERFORMER_DRAW_SCALE
    local tx = clamp(p.x + dir * TRUMPET.dropOffset * pScale,
      PLAY.x1 + t.w / 2 + 2, PLAY.x2 - t.w / 2 - 2)
    t.body:setPosition(tx, p.y + TRUMPET.dropYOffset * pScale)
    t.body:setAngle(0)
    t.body:setLinearVelocity(0, 0)
    t.body:setAngularVelocity(0)
    t.body:setActive(true)
    t.angle = 0
    t.pickupCooldown = TRUMPET.pickupCooldown
    print('[circus] trumpet dropped')
  end

  local function pickupTrumpet(p, t)
    if p.trumpet or t.carriedBy or not canPerform(p) then return end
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
              -- Only a performer who is ready to play may take the trumpet.
              if other and other.kind == 'performer' and canPerform(other)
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
    for i = 1, OUTFIT_COUNT do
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
      for i = 1, OUTFIT_COUNT do pool[#pool + 1] = i end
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
      unmet = false, unmetTimer = 0,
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
      if not r.leaving and not r.unmet and wishMet(r, stats) then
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

  local function newHintLight(theta, spread, spec)
    local function vary(amount)
      return 1 + (love.math.random() * 2 - 1) * amount
    end
    local fx = (HINT.fx + (spec.frequencyOffset or 0)) * (spec.speed or 1)
    return {
      theta = theta + (love.math.random() * 2 - 1) * spread.theta,
      ax = HINT.ax * (spec.axisScale or 1) * vary(spread.axis),
      ay = HINT.ay * (spec.axisScale or 1) * vary(spread.axis),
      fx = fx * vary(spread.frequency),
      fy = fx * (spec.ratio or 2) * vary(spread.frequency),
      phaseX = love.math.random() * TAU,
      phaseY = love.math.random() * TAU,
      breath = HINT.breath * vary(spread.breath),
      breathFreq = HINT.breathCycles * vary(spread.breathFrequency),
      breathPhase = love.math.random() * TAU,
    }
  end

  local function newHintLights()
    local lights = {}
    local base = love.math.random() * TAU
    for i = 0, 2 do
      lights[i + 1] = newHintLight(base + i * TAU / 3, HINT.spread, {
        ratio = i == 1 and 3 or 2,
        frequencyOffset = HINT.frequencyStep * i,
      })
    end
    lights[4] = newHintLight(
      love.math.random() * TAU, HINT.fourth.spread, {
        speed = HINT.fourth.speed,
        ratio = HINT.fourth.ratio,
        frequencyOffset = HINT.frequencyStep * 3,
        axisScale = HINT.fourth.axisScale,
      })
    return lights
  end

  local function spotPositionClear(x, y, ignore)
    local limit = STAGE.w * SPOT.minSeparationFactor
    local limitSq = limit * limit
    for i = 1, #spots do
      local s = spots[i]
      if s ~= ignore then
        local dx, dy = x - s.x, y - s.y
        if dx * dx + dy * dy < limitSq then return false end
      end
    end
    return true
  end

  local function findSpotPosition(wantHigh)
    -- The light can only reach as high as a stack of a third of the objects
    -- currently on stage would stand (each at its drawn height, actors
    -- included). That keeps the top of the light tied to what is buildable.
    local stackHeight = 0
    for i = 1, #objects do
      local o = objects[i]
      if o.kind == 'performer' then
        stackHeight = stackHeight
          + (o.strongman and STRONGMAN_ART_H or PERFORMER_ART_H)
      elseif o.shape == 'circle' then
        stackHeight = stackHeight + o.r * 2
      else
        stackHeight = stackHeight + (o.h or 0)
      end
    end
    local minY = math.max(BOUNDS.topY,
      math.min(FLOOR_Y - 1, FLOOR_Y - stackHeight / 3))
    local high = wantHigh and minY <= SPOT.highYMax
    local yMax = high and math.min(SPOT.highYMax, FLOOR_Y) or FLOOR_Y
    if minY > yMax then return nil end

    -- Now and then the follow spot finds the act again: a similar place to
    -- the previous spot, even while that one is still finishing. This only
    -- happens after an earlier judging has seen a performer succeed.
    if lastSpot ~= nil and lastSpot.hadPerformed
      and love.math.random() < SPOT.nearLastChance then
      local y = clamp(lastSpot.y + randomRange(-SPOT.nearLastOffset,
        SPOT.nearLastOffset), minY, yMax)
      local lo, hi = BOUNDS.spanAt(y)
      local x = clamp(lastSpot.x + randomRange(-SPOT.nearLastOffset,
        SPOT.nearLastOffset), lo, hi)
      if spotPositionClear(x, y, lastSpot) then return x, y, high end
    end

    for _ = 1, SPOT.positionTries do
      local y = randomRange(minY, yMax)
      local lo, hi = BOUNDS.spanAt(y)
      local x = randomRange(lo, hi)
      if spotPositionClear(x, y) then return x, y, high end
    end

    -- Deterministic fallback if random attempts keep landing near live spots.
    for y = minY, yMax, SPOT.positionGridStep do
      local lo, hi = BOUNDS.spanAt(y)
      for x = lo, hi, SPOT.positionGridStep do
        if spotPositionClear(x, y) then return x, y, high end
      end
    end
    return nil
  end

  local function spawnSpot()
    local wantHigh = love.math.random() < SPOT.highChance
    -- A big follow spot is twice the circumference, so twice the radius; it
    -- only comes out once the troupe on stage is big enough for it.
    local actors = 0
    for i = 1, #objects do
      if objects[i].kind == 'performer' then actors = actors + 1 end
    end
    local big = actors >= 5 and love.math.random() < SPOT.bigChance
    local x, y, high = findSpotPosition(wantHigh)
    if x == nil then
      print('[circus] no room for another spot')
      return false
    end
    local r = (high and SPOT.highRadius or SPOT.normalRadius)
      * (big and SPOT.bigScale or 1)

    spots[#spots + 1] = {
      phase = 'warn', t = 0,
      warn = SPOT.warn, onDuration = SPOT.onDuration, fadeDuration = SPOT.fadeDuration,
      x = x, y = y, r = r, high = high, big = big, lights = newHintLights(),
    }
    lastSpot = spots[#spots]
    print(string.format('[circus] spot %s%s at %d,%d r=%d t=%.1f',
      high and 'HIGH' or 'normal', big and ' BIG' or '', x, y, r, showTime))
    return true
  end

  local function triggerGameOver()
    if state ~= 'playing' and state ~= 'ending' then return end
    state = 'over'
    overTimer = 0
    if dragging then endDrag() end
    confirmBtn.enabled = false
    print(string.format('[circus] GAME OVER score=%d', score))
  end

  local function launchEgg(x, y, opts)
    local tx = clamp(
      x + randomRange(-EGG.targetJitterX, EGG.targetJitterX),
      PLAY.x1 + EGG.targetMarginX, PLAY.x2 - EGG.targetMarginX)
    local ty = clamp(
      y - 24 + randomRange(-EGG.targetJitterY, EGG.targetJitterY),
      EGG.targetTop, EGG.targetBottom)
    local sx, sy
    if opts and opts.fromX then
      -- Unmet wishes spit the egg straight out of their bubble.
      sx, sy = opts.fromX, opts.fromY
    else
      sx = clamp(
        tx + randomRange(-EGG.launchJitterX, EGG.launchJitterX),
        90, W - 90)
      sy = H + 40
    end
    local shot = {
      sx = sx, sy = sy,
      tx = tx, ty = ty,
      arc = opts and opts.arc or EGG.flightArc,
      t = 0,
      duration = randomRange(EGG.flightTime[1], EGG.flightTime[2]),
      angle = love.math.random() * math.pi * 2,
      spin = randomRange(-EGG.flightSpin, EGG.flightSpin),
    }
    eggShots[#eggShots + 1] = shot
    print(string.format('[circus] egg thrown from %d,%d to %d,%d',
      sx, sy, tx, ty))
    return shot
  end

  local function addEgg(x, y, opts)
    if state ~= 'playing' then return nil end
    eggs = math.min(EGG_MAX, eggs + 1)
    eggShake = 1
    print(string.format('[circus] rotten egg (%d/%d)', eggs, EGG_MAX))
    local shot = launchEgg(x, y, opts)
    if eggs >= EGG_MAX then
      -- Let the last egg fly and splat before the result screen appears.
      shot.final = true
      state = 'ending'
      endingTimer = nil
      if dragging then endDrag() end
    end
    return shot
  end

  local function updateEggEffects(dt)
    for i = #eggShots, 1, -1 do
      local e = eggShots[i]
      e.t = e.t + dt
      if e.t >= e.duration then
        local art = EGG.splatArt[love.math.random(1, #EGG.splatArt)]
        local iw, ih = draw.get(art):getDimensions()
        local scale = EGG.splatSize * randomRange(0.88, 1.08)
          / math.max(iw, ih)
        splats[#splats + 1] = {
          art = art, x = e.tx, y = e.ty,
          w = iw * scale, h = ih * scale,
          angle = randomRange(-0.25, 0.25),
          age = 0, bright = 1,
        }
        table.remove(eggShots, i)
        print(string.format('[circus] egg splat at %d,%d', e.tx, e.ty))
        if e.owner and e.owner.eggFx then
          e.owner.eggFx = e.owner.eggFx - 1
          if e.owner.eggFx <= 0 then e.owner.eggFx = nil end
        end
        if e.final then endingTimer = EGG.overDelay end
      end
    end

    for i = 1, #splats do
      local sp = splats[i]
      sp.age = sp.age + dt
      sp.bright = math.max(EGG.splatDark, sp.bright - dt / EGG.darkenTime)
    end
  end

  local function updateRequests(dt)
    for i = #requests, 1, -1 do
      local r = requests[i]
      r.age = r.age + dt
      if r.unmet then
        r.unmetTimer = r.unmetTimer - dt
        if r.unmetTimer <= 0 then
          local cx, cy = requestCenter(r)
          table.remove(requests, i)
          -- Roll the replacement now so it can appear exactly two seconds
          -- after the egg leaves, even if a random roll needs retries.
          unmetPending = {
            slot = r.slot,
            timer = REQUEST.unmetRespawn,
            wish = newAudienceRequest(r.slot),
          }
          print(string.format(
            '[circus] wish %d left unmet at %.1fs; egg flies out of its bubble',
            r.serial, now))
          addEgg(cx, cy, { fromX = cx, fromY = cy, arc = EGG.bubbleArc })
        end
      elseif r.leaving then
        r.leaveTimer = r.leaveTimer - dt
        if r.leaveTimer <= 0 then table.remove(requests, i) end
      end
    end
    if state ~= 'playing' or tutorial then return end

    if unmetPending then
      unmetPending.timer = unmetPending.timer - dt
      if unmetPending.wish == nil then
        unmetPending.wish = newAudienceRequest(unmetPending.slot)
      end
      if unmetPending.timer <= 0 then
        if unmetPending.wish then
          requests[#requests + 1] = unmetPending.wish
          printAudienceWish(unmetPending.wish)
          requestTimer = currentRequestDelay()
        else
          requestTimer = REQUEST.retryDelay
        end
        unmetPending = nil
      end
      return
    end

    requestTimer = requestTimer - dt
    if requestTimer > 0 then return end

    local active = 0
    for i = 1, #requests do
      local r = requests[i]
      if not r.leaving and not r.unmet then active = active + 1 end
    end
    if active >= REQUEST.max then
      -- A full house costs an egg: the oldest wish turns into it, then the
      -- slot stays empty for a short beat before a fresh wish appears.
      local oldest
      for i = 1, #requests do
        local r = requests[i]
        if not r.leaving and not r.unmet
          and (oldest == nil or r.serial < oldest.serial) then
          oldest = r
        end
      end
      if oldest then
        oldest.unmet = true
        oldest.unmetTimer = REQUEST.unmetMorph
        requestTimer = REQUEST.unmetMorph + REQUEST.unmetRespawn
        print(string.format(
          '[circus] %d wishes waiting at %.1fs: wish %d becomes an egg',
          REQUEST.max, now, oldest.serial))
        return
      end
      requestTimer = REQUEST.retryDelay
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
            if o.strongman then
              -- The strongman shows off twice before he tires, and then rests
              -- twice as long as the regular troupe.
              o.performCount = (o.performCount or 0) + 1
              if o.performCount < PERFORMER.strongman.performancesToTire then
                fatigue = 0
              else
                o.performCount = 0
                fatigue = fatigue * PERFORMER.strongman.fatigueMultiplier
              end
            end
            o.fatigueTime = fatigue
            o.performTime = PERFORMER_ART.performTime
            o.tiredPose = love.math.random(1, 2)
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
      -- The strongman has no outfit color. Key 0 keeps him eligible for
      -- uncolored wishes without matching a specific color request.
      local color = p.outfitIndex or 0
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
      if height >= HIGH_HEIGHT then
        stats.highColors[color] = true
        if trumpet then stats.highTrumpetColors[color] = true end
      end
      if height >= HIGHER_HEIGHT then
        stats.higherColors[color] = true
        if trumpet then stats.higherTrumpetColors[color] = true end
      end
    end
    checkRequests(stats)
    -- Only a spot whose judging actually saw a performer can be re-hit soon.
    s.hadPerformed = #performed > 0

    for i = 1, #debris do
      if state ~= 'playing' then break end
      local p = debris[i]
      -- A performer caught in the light panics. If the player is dragging
      -- them, the mouse grab is dropped at once and they fall straight down;
      -- their sprite then buzzes and turns pure black and white until the egg
      -- this produces has hit the wall.
      if p.held and dragging and dragging.obj == p then
        endDrag()
        p.body:setLinearVelocity(0, 0)
        p.body:setAngularVelocity(0)
        p.body:setAngle(0)
        p.angle = 0
      end
      p.eggFx = (p.eggFx or 0) + 1
      local shot = addEgg(p.x, p.y - 46 - (i - 1) * 32)
      if shot then
        shot.owner = p
      elseif p.eggFx then
        p.eggFx = p.eggFx > 1 and p.eggFx - 1 or nil
      end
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
        -- Jitter around the ramped interval: the average rate stays the same,
        -- but the rhythm stops sounding like a metronome.
        spotSpawnTimer = currentSpotInterval() * randomRange(
          SPOT.intervalJitter[1], SPOT.intervalJitter[2])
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
    lastSpot = nil
    tutorialSpot = nil
    spotSpawnTimer = 0
    showTime = 0
    stagehands = {}
    floats = {}
    eggShots = {}
    splats = {}
    endingTimer = nil
    requests = {}
    requestTimer = currentRequestDelay()
    unmetPending = nil
    tutorial = nil
    rules = nil
    blackFade = 0
    blackDir = 0
    score = 0
    eggs = 0
    eggShake = 0
    titleRise = 2
    hudSlide = 0
    overTimer = 0
    s.sessionTime = 0
    confirmBtn.enabled = false
    closeBtn.enabled = false
  end

  local function enterTutorialStaff()
    stagehands[1] = {
      side = 'left', age = 0, life = math.huge,
      prop = 'performer', carrying = false, leaving = false,
      leaveTimer = 0, tutorial = true,
      propObj = newObject('performer', 0, 0),
    }
    print('[circus] tutorial stagehand enters')
  end

  -- Only a start from the title screen plays the cover slide; finishing the
  -- tutorial leaves the stage uncovered.
  local function startGame(showCover)
    clearObjects()
    state = 'playing'
    score = 0
    eggs = 0
    eggShake = 0
    overTimer = 0
    titleRise = showCover and 0 or COVER.slideTime
    hudSlide = 0
    s.sessionTime = 0
    spots = {}
    lastSpot = nil
    tutorialSpot = nil
    spotSpawnTimer = SPOT.firstDelay
    showTime = 0
    stagehands = {}
    floats = {}
    eggShots = {}
    splats = {}
    endingTimer = nil
    requests = {}
    requestTimer = currentRequestDelay()
    requestSerial = 0
    unmetPending = nil
    performerCount = 0
    stagehandTimer = STAGEHAND.initialTimer
    tutorial = nil
    rules = nil
    closeBtn.enabled = false

    if not tutorialSeen then
      tutorial = { phase = 'wait', t = 0 }
      print('[circus] tutorial start')
      return
    end

    spawnOpening()
    print('[circus] game start')
  end

  finishTutorial = function ()
    if tutorial == nil or tutorial.phase ~= 'rules' then return end
    tutorialSeen = true
    print('[circus] tutorial complete')
    startGame(false)
  end

  closeRules = function ()
    if tutorial == nil or tutorial.phase ~= 'rules' or rules == nil
      or rules.closing then return end
    rules.closing = true
    closeBtn.enabled = false
    blackDir = 1
  end

  local function beginDrag(o, x, y)
    if o.riding then breakRide(o) end
    if o.rider then breakRide(o.rider) end
    o.held = true
    -- Grab above the waist or below it; each hand-drawn pose is one of those.
    if o.kind == 'performer' then
      o.dragPose = y < o.y and 1 or 2
    end
    dragging = { obj = o }
    attachDragJoint(x, y)
  end

  local function finishDrag()
    endDrag()
  end

  -- How far above the support's centre the rider's feet rest. The strongman
  -- drawing is much taller than his collider, so riders stand on his head
  -- instead of sinking into his chest.
  local function rideLift(p, support)
    if support.strongman then return STRONGMAN_ART_H - support.r end
    if p.strongman and support.kind == 'performer' then
      return PERFORMER_ART_H - support.r
    end
    return support.r
  end

  -- The strongman's tall drawing is a wide platform: a rider aimed anywhere
  -- over his upper body can mount and be snapped onto the top of the art.
  local function overStrongmanBack(p, b, x, y)
    local top = b.y - rideLift(p, b)
    return y >= top - p.r and y < b.y
      and math.abs(x - b.x)
        <= STRONGMAN_ART_W / 2 + p.r * PERFORMER.mount.dxFactor
  end

  local function canMount(p, support)
    local mount = PERFORMER.mount
    -- Once the perform animation is over, a tired performer cannot climb and
    -- is no longer a platform.
    if isTiredForMount(p) then return false end
    if support.kind == 'performer' and isTiredForMount(support) then
      return false
    end
    if support.kind == 'ladder' then
      -- The ladder has no round support radius; snap near its top platform.
      local topX, topY = support.body:getWorldPoint(0, -support.h / 2)
      local dx, dy = p.x - topX, p.y - topY
      return dy < 0 and math.abs(dx) <= p.r * mount.ladderReachX
        and distance(p.x, p.y, topX, topY)
          <= p.r + support.h * mount.ladderReachY
    end
    -- When the strongman is involved, the visual seat sits on the top of the
    -- art rather than on the collision circle.
    if support.strongman then
      return overStrongmanBack(p, support, p.x, p.y)
    end
    if p.strongman and support.kind == 'performer' then
      local seatX = support.x
      local seatY = support.y - rideLift(p, support) - p.r
      local dx, dy = p.x - seatX, p.y - seatY
      return dy < p.r and math.abs(dx) <= p.r * mount.dxFactor
        and distance(p.x, p.y, seatX, seatY) <= p.r + mount.gap
    end
    local dx, dy = p.x - support.x, p.y - support.y
    return dy < 0 and math.abs(dx) <= p.r * mount.dxFactor
      and distance(p.x, p.y, support.x, support.y)
        <= p.r + support.r + mount.gap
  end

  local function updatePerformers(dt)
    for i = 1, #objects do
      local o = objects[i]
      if o.kind == 'performer' then
        o.fatigueTime = math.max(0, o.fatigueTime - dt)
        o.dizzyTime = math.max(0, o.dizzyTime - dt)
        o.performTime = math.max(0, o.performTime - dt)
        o.mountCooldown = math.max(0, o.mountCooldown - dt)
        o.mountGrace = math.max(0, o.mountGrace - dt)
        -- Dizziness drops the trumpet at once. Scoring sets fatigue but keeps
        -- the instrument through the perform animation (so the playing pose
        -- shows it); it falls aside only when the performer slumps.
        if o.trumpet and (o.dizzyTime > 0
          or (o.fatigueTime > 0 and o.performTime <= 0)) then
          dropTrumpet(o)
        end
        -- Once the perform animation ends, fatigue ends any stack the
        -- performer is part of: a tired performer neither rides nor carries a
        -- rider.
        if isTiredForMount(o) then
          if o.riding then breakRide(o) end
          if o.rider then breakRide(o.rider) end
        end
        setPerformerCollider(o, performerPose(o))
      end
    end
  end

  ---------------------------------------------------------------------------
  -- Box2D world and contacts

  local function dizzyPerformer(o)
    if dizzyImmune(o) then return end
    if o.dizzyTime == 0 then
      print('[circus] performer knocked dizzy')
    end
    o.dizzyTime = PERFORMER.dizzyTime
    -- Defer releasing the ride until Box2D unlocks the world.
    if o.riding then o.knockedOff = true end
  end

  local function preSolve(fa, fb, contact)
    if state ~= 'playing' then return end
    -- The tutorial is about placing, not surviving impacts; keep it calm.
    if tutorial then return end
    local a, b = fa:getUserData(), fb:getUserData()
    -- A rider and their support stay in contact while balancing.
    if a and b and (a.riding == b or b.riding == a) then return end
    local performerA = a and a.kind == 'performer'
    local performerB = b and b.kind == 'performer'
    if not performerA and not performerB then return end

    -- A standing performer's circle touches at one point, but a collapsed pose
    -- is built from boxes and can touch at two, so test every contact point.
    local positions = { contact:getPositions() }
    if #positions < 2 then return end
    local nx, ny = contact:getNormal()
    local fastest = -math.huge
    for i = 1, #positions, 2 do
      local x, y = positions[i], positions[i + 1]
      local ax, ay = fa:getBody():getLinearVelocityFromWorldPoint(x, y)
      local bx, by = fb:getBody():getLinearVelocityFromWorldPoint(x, y)
      -- Contact-point velocities include rotation, so a tipping plank can hit
      -- hard at its end. Project onto the normal to measure closing speed.
      local closing = (ax - bx) * nx + (ay - by) * ny
      if closing > fastest then fastest = closing end
    end
    if fastest < PERFORMER.dizzyImpactSpeed then return end
    if performerA then dizzyPerformer(a) end
    if performerB then dizzyPerformer(b) end
  end

  love.physics.setMeter(PHYSICS.meter)
  world = love.physics.newWorld(0, GRAVITY, true)
  world:setCallbacks(nil, nil, preSolve)

  local function staticBox(cx, cy, w, h, angle)
    local body = love.physics.newBody(world, cx, cy, 'static')
    local shape = love.physics.newRectangleShape(0, 0, w, h, angle or 0)
    local fixture = love.physics.newFixture(body, shape)
    fixture:setFriction(PHYSICS.wall.friction)
    fixture:setRestitution(PHYSICS.wall.restitution)
    return fixture
  end

  -- A closed boundary keeps every admitted body on stage, including held props.
  -- The sides and roof come from circus_bounds, which fits them to the art;
  -- the floor stays the authored straight line.
  local midX = (PLAY.x1 + PLAY.x2) / 2
  local playW = PLAY.x2 - PLAY.x1
  local wall = PHYSICS.wall
  floorFixture = staticBox(midX, FLOOR_Y + wall.inset, playW + wall.thickness * 2, wall.thickness)
  for i = 1, #BOUNDS.walls do
    local b = BOUNDS.walls[i]
    staticBox(b.x, b.y, b.w, b.h, b.angle)
  end

  local function surfaceSpeed(support)
    local bestNormalY = PHYSICS.surfaceNormalThreshold
    local speed = 0
    for _, contact in ipairs(support.body:getContacts()) do
      if contact:isTouching() then
        local fa, fb = contact:getFixtures()
        local _, ny = contact:getNormal()
        local below = fb
        if ownsFixture(support, fb) then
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

  local function rideSeat(p)
    local support = p.riding
    if support.kind == 'ladder' then
      return support.body:getWorldPoint(0, -support.h / 2 - p.r)
    end
    return support.x, support.y - rideLift(p, support) - p.r
  end

  local function updateRideTarget(p, offset)
    local support = p.riding
    local x, y
    if support.kind == 'ladder' then
      x, y = offset, -support.h / 2 - p.r
    elseif support.kind == 'ball' then
      local span = p.r + support.r
      -- Keep the seat above the ball even as it rotates.
      x, y = offset, -math.sqrt(span * span - offset * offset)
    else
      -- Performers (especially the strongman) have a flat, tall seat.
      x, y = offset, -rideLift(p, support) - p.r
    end
    p.rideJoint:setLinearOffset(support.body:getLocalVector(x, y))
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
    if support.kind == 'ladder' then
      -- The ladder is part of the set, so there is no support to steer; just
      -- keep the rider seated and let a fast sideways landing topple them.
      local vx = p.body:getLinearVelocity()
      if p.mountGrace <= 0 and math.abs(vx) > PERFORMER.balance.speedLimit then
        topple(p, vx)
        return
      end
      updateRideTarget(p, 0)
      p.lean = p.lean * math.max(0, 1 - dt * PERFORMER.balance.leanFollow)
      return
    end
    local fastest = balanceSpeed(p)
    local bal = PERFORMER.balance
    if p.mountGrace <= 0 and math.abs(fastest) > bal.speedLimit then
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

  local function mountRider(p, b, snap)
    p.awaitingLanding = false
    p.riding = b
    b.rider = p
    p.mountGrace = PERFORMER.mount.settleTime
    if snap then
      -- The strongman's drawing is much taller than his collider, so snap the
      -- rider onto the top instead of leaving it buried in the big body.
      local seatX, seatY = rideSeat(p)
      p.body:setPosition(seatX, seatY)
      p.body:setLinearVelocity(0, 0)
      p.body:setAngularVelocity(0)
      p.body:setAngle(0)
      p.x, p.y = seatX, seatY
      p.lean = 0
    end
    p.rideJoint = love.physics.newMotorJoint(b.body, p.body,
      PERFORMER.mount.jointFrequency, true)
    p.rideJoint:setMaxForce(p.body:getMass() * GRAVITY
      * PERFORMER.mount.rideMaxForceGravity)
    p.rideJoint:setMaxTorque(0)
    updateRideTarget(p, 0)
  end

  local function updateRiders()
    for i = 1, #objects do
      local b = objects[i]
      local canSupport = b.kind == 'ball' or b.kind == 'ladder'
        or (b.kind == 'performer' and not isDizzy(b) and not isTiredForMount(b))
      if canSupport and not b.held and b.rider == nil then
        for j = 1, #objects do
          local p = objects[j]
          -- A performer dropped towards a support may still be "landing";
          -- mounting counts as the landing, so it can perch without touching
          -- the floor first. Real dizziness still prevents it, and a tired
          -- performer can neither climb nor be used as a platform.
          if p.kind == 'performer' and not p.held and p.dizzyTime == 0
            and not isTiredForMount(p) and p.riding == nil
            and p.mountCooldown == 0
            and canMount(p, b) then
            mountRider(p, b, b.strongman == true)
            if b.kind == 'ladder' then
              print('[circus] performer perches on ladder')
            elseif b.strongman then
              print('[circus] performer mounts strongman')
            end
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
        local seatX, seatY = rideSeat(p)
        local slip = b.kind == 'ladder'
          and p.r * PERFORMER.mount.ladderSlip
          or p.r * PERFORMER.mount.slipFactor
        if p.knockedOff then
          breakRide(p)
        elseif p.mountGrace <= 0
          and math.abs(vx) > PERFORMER.balance.speedLimit then
          topple(p, vx)
        elseif distance(p.x, p.y, seatX, seatY) > slip then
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
      p.performTime = PERFORMER_ART.performTime
      p.tiredPose = love.math.random(1, 2)
      p.fatigueTime = currentFatigueDuration()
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
    if tutorial.phase == 'wait' then
      tutorial.t = tutorial.t + dt
      if tutorial.t < TUTORIAL.startDelay then return end
      tutorial.phase = 'offer'
      tutorial.t = 0
      enterTutorialStaff()
    end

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
        rules = { t = 0, closing = false }
      end
    elseif tutorial.phase == 'rules' and not rules.closing then
      rules.t = rules.t + dt
      if rules.t >= RULES.slideTime then closeBtn.enabled = true end
    end
  end

  local function updatePlaying(dt)
    s.sessionTime = s.sessionTime + dt
    if titleRise < 1.2 then titleRise = titleRise + dt end
    -- Let the scene fade in fully before the HUD slides into place.
    if titleRise >= COVER.slideTime and blackDir == 0 then
      hudSlide = math.min(1, hudSlide + dt / HUD.slideTime)
    end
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

  local function coverProgress()
    if state == 'title' then return 0 end
    return math.min(1, titleRise / COVER.slideTime)
  end

  local function coverVisible()
    return coverProgress() < 1
  end

  local function drawCoverArt(name, x, y, ax, ay)
    local iw = draw.get(name):getDimensions()
    draw.img(name, x, y, iw * COVER_SCALE, nil, ax, ay)
  end

  local function drawCover()
    local p = coverProgress()
    if p >= 1 then return end
    local e = (p < 0.5 and p ^ 3 * 4 or 1 - (1 - p) ^ 3 * 4)
    local slide = H * e
    love.graphics.setColor(1, 1, 1, 1)
    drawCoverArt(COVER.title, W / 2, H * COVER.titleY - slide)
    drawCoverArt(COVER.juggler, W * COVER.jugglerX, H / 2 + slide)
    draw.img('frame', W / 2, BG_H / 2, W, BG_H)
    drawCoverArt(COVER.signature, W * COVER.signatureX,
      H * COVER.signatureY + slide, 1, 1)
  end

  local function drawFrame()
    draw.img('frame', W / 2, BG_H / 2, W, BG_H)
  end

  local function spotAlpha(s)
    if s.phase == 'on' then
      return math.min(1, s.t / 0.10) * math.min(1, (s.onDuration - s.t) / 0.16)
    elseif s.phase == 'fade' then
      return math.max(0, 1 - s.t / s.fadeDuration)
    end
    return 0
  end

  -- Warning hints grow brighter as their countdown runs out. The guided
  -- tutorial spot keeps its full strength.
  local function hintStrength(s)
    if s.tutorial then return 1 end
    return clamp(s.t / s.warn, 0, 1)
  end

  -- A big spot's warning hunts and blurs on the same relative scale as its
  -- pool, so the extra circumference does not read as a different animation.
  local function hintLayout(s)
    -- Damped Lissajous follow spots: each light sweeps a harmonic path while
    -- the envelope contracts the whole pattern onto the spot. The light pool
    -- starts small and blooms to the final radius, with a little focus hunt.
    local p = clamp(s.t / s.warn, 0, 1)
    -- Slow start, fast finish: the hint keeps most of its swing until late,
    -- then collapses into the spot. The blur clears the same way.
    local env = 1 - p ^ HINT.easePower
    local bloom = p * p * (3 - 2 * p)
    local remain = s.warn - s.t
    local count = remain > HINT.join and 3 or 4
    local k = s.big and SPOT.bigScale or 1

    local layout = {}
    for i = 1, count do
      local h = s.lights[i]
      -- Keep the sweep centre inside the fitted tent shape; the pool itself
      -- may overhang the floor the same way the real spotlight does.
      local lo, hi = BOUNDS.spanAt(s.y)
      local ax = math.min(h.ax * k, s.x - lo, hi - s.x)
      local ay = math.min(h.ay * k, s.y - BOUNDS.topY, FLOOR_Y - s.y)
      local u = ax * math.sin(TAU * h.fx * p + h.phaseX)
      local v = ay * math.sin(TAU * h.fy * p + h.phaseY)
      local ct, st = math.cos(h.theta), math.sin(h.theta)
      local hunt = 1 + h.breath * (1 - p)
        * math.sin(TAU * h.breathFreq * p + h.breathPhase)
      layout[i] = {
        x = s.x + env * (u * ct - v * st),
        y = s.y + env * (u * st + v * ct),
        r = s.r * (HINT.growStart + (1 - HINT.growStart) * bloom) * hunt,
        a = i == 4 and clamp((HINT.join - remain) / 0.3, 0, 1) or 1,
      }
    end
    return layout
  end

  -- Warning lights start as heavy gaussian blobs and sharpen into the real
  -- circle. The mask is drawn at half resolution, blurred with a separable
  -- gaussian and stretched back to 2x: a very wide blur stays cheap and the
  -- small upscale hides the sampling. The region covers every hint position
  -- plus the widest blur tail. Coverage lives in the red channel of an opaque
  -- black canvas; the game clears through a wrapper that drops alpha, so
  -- transparent canvases are not safe here.
  local hintFx = { baseW = 700, baseH = 560 }
  hintFx.scene = s

  -- A big spot's warning effect covers a proportionally larger region so the
  -- wider hunt and the heavier blur are not clipped by the mask canvas.
  function hintFx.region(s)
    local k = s.big and SPOT.bigScale or 1
    return hintFx.baseW * k, hintFx.baseH * k
  end

  hintFx.blurShader = love.graphics.newShader([[
    extern vec2 dir;
    extern number sigma;
    vec4 effect(vec4 color, Image tex, vec2 tc, vec2 sc) {
      vec4 sum = vec4(0.0);
      number total = 0.0;
      for (int i = -6; i <= 6; i++) {
        number d = float(i) * sigma * 0.7;
        number w = exp(-(d * d) / (2.0 * sigma * sigma));
        sum += Texel(tex, tc + dir * d) * w;
        total += w;
      }
      return sum / total;
    }
  ]])

  -- The warning reveal is the bright art seen through the blurred mask.
  hintFx.revealShader = love.graphics.newShader([[
    extern Image bg;
    extern vec2 regionOrigin;
    extern vec2 regionSize;
    extern vec2 bgSize;
    extern number revealAlpha;
    vec4 effect(vec4 color, Image tex, vec2 tc, vec2 sc) {
      vec4 m = Texel(tex, tc);
      vec2 pos = regionOrigin + tc * regionSize;
      vec4 b = Texel(bg, pos / bgSize);
      return vec4(b.rgb, m.r * revealAlpha);
    }
  ]])

  hintFx.tintShader = love.graphics.newShader([[
    extern vec3 tint;
    extern number tintAlpha;
    vec4 effect(vec4 color, Image tex, vec2 tc, vec2 sc) {
      vec4 m = Texel(tex, tc);
      return vec4(tint, m.r * tintAlpha);
    }
  ]])

  function hintFx.origin(s)
    local w, h = hintFx.region(s)
    return s.x - w / 2, s.y - h / 2
  end

  -- Paint the hint circles into the mask and blur it. Runs once per spot per
  -- frame, before both the backdrop reveal and the front tint use the result.
  function hintFx.update(s)
    local regionW, regionH = hintFx.region(s)
    local halfW, halfH = regionW / 2, regionH / 2
    local k = s.big and SPOT.bigScale or 1
    local c = s.hint
    if c == nil then
      c = {
        mask = love.graphics.newCanvas(halfW, halfH),
        blur = love.graphics.newCanvas(halfW, halfH),
      }
      c.mask:setFilter('linear', 'linear')
      c.blur:setFilter('linear', 'linear')
      s.hint = c
    end
    local p = clamp(s.t / s.warn, 0, 1)
    -- Same slow-then-fast curve as the hint swing: the light holds its
    -- softness for most of the warning, then comes into focus.
    local sigma = math.max(0.001,
      HINT.blurMax * k * (1 - p ^ HINT.easePower) * 0.5)
    local layout = hintLayout(s)
    local x0, y0 = hintFx.origin(s)
    local capturing = hintFx.scene.pause
      and hintFx.scene.pause.capturing
    -- The pause snapshot draws the show into a canvas; restore that target
    -- instead of assuming we always return to the screen.
    local prevCanvas = love.graphics.getCanvas()

    love.graphics.push()
    love.graphics.origin()
    love.graphics.setCanvas(c.mask)
    love.graphics.clear(0, 0, 0)
    if capturing then love.graphics.setScissor() end
    love.graphics.push()
    love.graphics.scale(0.5, 0.5)
    love.graphics.translate(-x0, -y0)
    love.graphics.setBlendMode('alpha')
    for i = 1, #layout do
      local h = layout[i]
      love.graphics.setColor(1, 1, 1, h.a)
      love.graphics.circle('fill', h.x, h.y, h.r)
    end
    love.graphics.pop()

    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.setShader(hintFx.blurShader)
    hintFx.blurShader:send('dir', { 1 / halfW, 0 })
    hintFx.blurShader:send('sigma', sigma)
    love.graphics.setCanvas(c.blur)
    love.graphics.clear(0, 0, 0)
    if capturing then love.graphics.setScissor() end
    love.graphics.draw(c.mask, 0, 0)
    hintFx.blurShader:send('dir', { 0, 1 / halfH })
    love.graphics.setCanvas(c.mask)
    love.graphics.clear(0, 0, 0)
    if capturing then love.graphics.setScissor() end
    love.graphics.draw(c.blur, 0, 0)
    love.graphics.setShader()
    love.graphics.setCanvas(prevCanvas)
    love.graphics.pop()
  end

  function hintFx.drawReveal(s)
    local c = s.hint
    if not c then return end
    local x0, y0 = hintFx.origin(s)
    local p = hintStrength(s)
    local reveal = SPOT.hintRevealStartAlpha
      + (SPOT.hintRevealAlpha - SPOT.hintRevealStartAlpha) * p
    love.graphics.setBlendMode('alpha')
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.setShader(hintFx.revealShader)
    hintFx.revealShader:send('bg', draw.get(BG.bright))
    hintFx.revealShader:send('regionOrigin', { x0, y0 })
    local regionW, regionH = hintFx.region(s)
    hintFx.revealShader:send('regionSize', { regionW, regionH })
    hintFx.revealShader:send('bgSize', { W, BG_H })
    hintFx.revealShader:send('revealAlpha', reveal)
    love.graphics.draw(c.mask, x0, y0, 0, 2, 2)
    love.graphics.setShader()
    love.graphics.setColor(1, 1, 1, 1)
  end

  function hintFx.drawTint(s)
    local c = s.hint
    if not c then return end
    local x0, y0 = hintFx.origin(s)
    local p = hintStrength(s)
    local filter = SPOT.filter
    local tint = SPOT.hintTintStartAlpha
      + (SPOT.hintTintAlpha - SPOT.hintTintStartAlpha) * p
    love.graphics.setBlendMode('alpha')
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.setShader(hintFx.tintShader)
    hintFx.tintShader:send('tint', { filter[1], filter[2], filter[3] })
    hintFx.tintShader:send('tintAlpha', tint)
    love.graphics.draw(c.mask, x0, y0, 0, 2, 2)
    love.graphics.setShader()
    love.graphics.setColor(1, 1, 1, 1)
  end

  local function drawReveal(shape, alpha)
    if alpha <= 0 then return end
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.stencil(shape, 'replace', 1)
    love.graphics.setStencilTest('greater', 0)
    love.graphics.setColor(1, 1, 1, alpha)
    draw.img(BG.bright, W / 2, BG_H / 2, W, BG_H)
    love.graphics.setStencilTest()
    love.graphics.setColor(1, 1, 1, 1)
  end

  local function drawSpotBackdrop(s)
    if s == nil then return end
    if s.phase == 'warn' then
      hintFx.update(s)
      hintFx.drawReveal(s)
    else
      drawReveal(function ()
        love.graphics.circle('fill', s.x, s.y, s.r)
      end, spotAlpha(s))
    end
  end

  local function drawSpotBackdrops()
    for i = 1, #spots do drawSpotBackdrop(spots[i]) end
    drawSpotBackdrop(tutorialSpot)
  end

  local function drawBackground()
    love.graphics.clear(0.045, 0.045, 0.05)
    -- Clearing re-arms the director's letterbox scissor; the pause overlay's
    -- snapshot canvas is not the screen, so disable it for that capture.
    if s.pause and s.pause.capturing then love.graphics.setScissor() end
    love.graphics.setColor(1, 1, 1, 1)
    local p = coverProgress()
    if p >= 1 then
      draw.img(BG.dark, W / 2, BG_H / 2, W, BG_H)
    else
      draw.img(BG.bright, W / 2, BG_H / 2, W, BG_H)
      if p > 0 then
        love.graphics.setColor(1, 1, 1, p)
        draw.img(BG.dark, W / 2, BG_H / 2, W, BG_H)
        love.graphics.setColor(1, 1, 1, 1)
      end
    end
    drawSpotBackdrops()
    if not coverVisible() then drawFrame() end
  end

  -- Stains live on the tent wall behind the actors and dry dark; spotlights do
  -- not light them back up.
  local function drawSplats()
    for i = 1, #splats do
      local sp = splats[i]
      local grow = 0.6 + 0.4 * math.min(1, sp.age / 0.12)
      love.graphics.setColor(sp.bright, sp.bright, sp.bright, 1)
      draw.img(sp.art, sp.x, sp.y, sp.w * grow, sp.h * grow,
        0.5, 0.5, sp.angle)
    end
    love.graphics.setColor(1, 1, 1, 1)
  end

  local function drawEggShots()
    for i = 1, #eggShots do
      local e = eggShots[i]
      local u = clamp(e.t / e.duration, 0, 1)
      local x = e.sx + (e.tx - e.sx) * u
      local y = e.sy + (e.ty - e.sy) * u
        - e.arc * 4 * u * (1 - u)
      love.graphics.setColor(1, 1, 1, 1)
      draw.img(EGG.art, x, y, EGG_DRAW_W, EGG_DRAW_H, 0.5, 0.5,
        e.angle + e.spin * e.t)
    end
  end

  local function drawMiniTrumpet(x, y, scale, angle)
    local def = KINDS.trumpet
    love.graphics.setColor(1, 1, 1, 1)
    draw.img(def.art, x, y, def.w * scale, def.h * scale, 0.5, 0.5, angle or 0)
  end

  local function drawPerformer(o)
    local pose = performerPose(o)
    local artSet = o.strongman and STRONGMAN_ART or PERFORMER_ART
    local poseScale = o.strongman and STRONGMAN_ART_SCALE or PERFORMER_ART_SCALE
    -- Carrying the trumpet keeps the ordinary pose with the instrument stuck
    -- on top; the combined ready-to-play drawing is only the perform pose.
    local joint = o.trumpet and pose == 'perform'
    local art, scale, ax, ay
    local outfitIndex = o.outfitIndex or 1
    if joint then
      local trumpet = o.strongman and STRONGMAN_TRUMPET or TRUMPET_ART
      art = o.strongman and trumpet.art
        or string.format(trumpet.art, outfitIndex)
      scale = o.strongman and STRONGMAN_TRUMPET_SCALE or TRUMPET_ART_SCALE
      ax, ay = trumpet.anchorX, 1
    else
      local poseArt = artSet.poses[pose]
      art = o.strongman and poseArt or string.format(poseArt, outfitIndex)
      scale = poseScale
      ax = 0.5
      ay = (pose == 'dragUpper' or pose == 'dragLower') and 0.5 or 1
    end
    local iw, ih = draw.get(art):getDimensions()
    local w, h = iw * scale, ih * scale
    local x, y = o.x, o.y
    if pose == 'dizzy' then
      x = x + math.sin(now * 12 + o.seed) * 4
    end
    -- Fly-wing buzz for a performer whose egg is on its way to the wall.
    local jx, jy, jr = 0, 0, 0
    if o.eggFx then
      local buzz = now * 44
      jx = math.sin(buzz + o.seed) * 3.5
      jy = math.cos(buzz * 1.7 + o.seed) * 3
      jr = math.sin(buzz * 1.3 + o.seed) * 0.04
    end
    -- Non-held poses hang from their feet, a point on the bottom of the body.
    local footY = (ay == 1) and o.r or 0

    love.graphics.push()
    love.graphics.translate(x + jx, y + jy)
    -- Follow the body's physics rotation around its origin.
    love.graphics.rotate((o.angle or 0) + jr)
    love.graphics.translate(0, footY)
    love.graphics.rotate(o.lean or 0)
    love.graphics.setColor(1, 1, 1, 1)
    if o.eggFx then love.graphics.setShader(EGG_SHADER) end
    draw.img(art, 0, 0, w, h, ax, ay, 0)
    if o.trumpet and not joint then
      local bodyScale = o.strongman and STRONGMAN_DRAW_SCALE
        or PERFORMER_DRAW_SCALE
      drawMiniTrumpet(TRUMPET.carryX * bodyScale,
        -footY + TRUMPET.carryY * bodyScale,
        TRUMPET.carryScale, -0.08)
    end
    if o.eggFx then love.graphics.setShader() end
    love.graphics.pop()

    if pose == 'tired1' or pose == 'tired2' then
      -- Hang the label just above the drawn head, following the body's
      -- rotation so it stays attached to the collapsed pose.
      local lx, ly = o.body:getWorldPoint(0, o.r - h - 7)
      printCentered('TIRED', 14, lx, ly, C.blue)
    end
  end

  local function drawProp(o, tint)
    local def = KINDS[o.kind]
    local w, h
    if def.shape == 'circle' then
      w, h = o.r * 2, o.r * 2
    else
      w, h = o.w, o.h
    end
    if tint then
      love.graphics.setColor(tint[1], tint[2], tint[3], 1)
    else
      love.graphics.setColor(1, 1, 1, 1)
    end
    draw.img(def.art, o.x, o.y, w, h, 0.5, 0.5, o.angle or 0)
  end

  local function drawObjectRaw(o)
    if o.kind == 'performer' then
      drawPerformer(o)
    else
      drawProp(o)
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

  local function drawSpot(s)
    if s == nil then return end
    -- No visual difference between normal and high spots for now.
    local light = SPOT.light
    local x, y, r = s.x, s.y, s.r

    if s.phase == 'warn' then
      hintFx.drawTint(s)
      if s.tutorial then
        love.graphics.setColor(light[1], light[2], light[3], 0.9)
        love.graphics.setLineWidth(2)
        dashedCircle(x, y, r, 30, 0.55)
      end
    else
      local a = spotAlpha(s)
      local filter = SPOT.filter
      love.graphics.setBlendMode('alpha')
      love.graphics.setColor(filter[1], filter[2], filter[3],
        SPOT.filterConeAlpha * a)
      local coneTop = math.min(STAGE.y, y - 12)
      love.graphics.polygon('fill', x - 22, coneTop, x + 22, coneTop,
        x + r, y, x - r, y)
      love.graphics.setColor(filter[1], filter[2], filter[3],
        SPOT.filterCircleAlpha * a)
      love.graphics.circle('fill', x, y, r)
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
    local preview = h.propObj
    local pw, ph, art
    if preview.kind == 'performer' then
      if preview.strongman then
        art = STRONGMAN_ART.poses.ord
        local iw, ih = draw.get(art):getDimensions()
        ph = STRONGMAN_ART_H
        pw = iw * ph / ih
      else
        art = string.format(PERFORMER_ART.poses.ord, preview.outfitIndex or 1)
        local iw, ih = draw.get(art):getDimensions()
        ph = PERFORMER_ART_H
        pw = iw * ph / ih
      end
    else
      local def = KINDS[preview.kind]
      if def.shape == 'circle' then
        pw, ph = preview.r * 2, preview.r * 2
      else
        pw, ph = preview.w, preview.h
      end
    end
    -- Fit larger props inside the bubble without shrinking small ones.
    local scale = math.min(STAGEHAND.previewScale,
      STAGEHAND.previewMaxWidth / pw,
      STAGEHAND.previewMaxHeight / ph)

    love.graphics.push()
    love.graphics.translate(bx, by + STAGEHAND.previewYOffset)
    love.graphics.scale(scale)
    if art then
      love.graphics.setColor(1, 1, 1, 1)
      draw.img(art, 0, 0, pw, ph, 0.5, 0.5)
    else
      preview.x, preview.y = 0, 0
      drawProp(preview)
    end
    love.graphics.pop()

    if not h.tutorial then
      local remain = math.max(0, math.ceil(h.life - h.age))
      love.graphics.setFont(font(15))
      love.graphics.print(string.format('%ds', remain), bx - 12, by - 80)
    end
  end

  ---------------------------------------------------------------------------
  -- Tutorial hints

  local function drawHand(sprite, x, y, alpha, scale)
    local iw, ih = draw.get(sprite):getDimensions()
    -- A pale backing keeps the dark hand readable over the dark stage.
    love.graphics.setColor(0.99, 0.95, 0.80, 0.30 * alpha)
    love.graphics.circle('fill', x, y, iw * scale * 0.42)
    love.graphics.setColor(1, 1, 1, alpha)
    draw.img(sprite, x, y, iw * scale, ih * scale)
  end

  -- The hand waits for the hint moment to settle, fades in slowly, and fades
  -- out quickly when the hint goes away.
  local hintHand = {
    key = nil, t0 = 0, alpha = 0, delay = 0, triggered = false, shown = false,
    x1 = 0, y1 = 0, x2 = 0, y2 = 0, period = 1.7,
  }

  local function showHintHand(key, x1, y1, x2, y2, period)
    if hintHand.key ~= key then
      hintHand.key = key
      hintHand.t0 = now
    end
    hintHand.x1, hintHand.y1 = x1, y1
    hintHand.x2, hintHand.y2, hintHand.period = x2, y2, period
    hintHand.shown = true
  end

  local function updateHintHand()
    hintHand.shown = false
    if tutorial and tutorial.phase == 'offer' then
      local h = stagehands[1]
      if not dragging and h and h.age >= STAGEHAND.enterTime then
        local bx, by = bubbleCenter(h)
        showHintHand('offer', bx, by + 10,
          TUTORIAL.drop.x, TUTORIAL.drop.y, 1.7)
      end
    elseif tutorial and tutorial.phase == 'warn' and tutorial.frozen
      and not tutorial.inside then
      local p, spot = tutorialPerformer(), tutorialSpot
      if p and spot then
        showHintHand('warn', p.x, p.y - 20, spot.x, spot.y, 1.4)
      end
    end

    if hintHand.shown then
      if not hintHand.triggered then
        hintHand.triggered = true
        hintHand.delay = TUTORIAL.handDelay
      end
      hintHand.delay = math.max(0, hintHand.delay - STEP)
      if hintHand.delay == 0 then
        -- Restart the travel loop as the hand starts to appear.
        if hintHand.alpha == 0 then hintHand.t0 = now end
        hintHand.alpha = math.min(1,
          hintHand.alpha + STEP / TUTORIAL.handFadeIn)
      end
    else
      hintHand.triggered = false
      hintHand.delay = 0
      hintHand.alpha = math.max(0,
        hintHand.alpha - STEP / TUTORIAL.handFadeOut)
      if hintHand.alpha == 0 then hintHand.key = nil end
    end
  end

  local function drawHintHand()
    if hintHand.alpha <= 0 then return end
    local cycle = ((now - hintHand.t0) % hintHand.period) / hintHand.period
    local t = math.min(1, cycle / 0.6)
    local ease = t * t * (3 - 2 * t)
    local alpha = hintHand.alpha * math.min(1, cycle / 0.08)
    if cycle > 0.72 then
      alpha = alpha * math.max(0, 1 - (cycle - 0.72) / 0.28)
    end
    love.graphics.setColor(1, 0.86, 0.45, 0.55 * alpha)
    love.graphics.setLineWidth(2)
    love.graphics.circle('line', hintHand.x2, hintHand.y2,
      16 + math.sin(now * 5) * 4)
    -- Grab while carrying, then open the hand at the destination.
    local sprite = cycle < 0.6 and 'hand-grab' or 'hand-open'
    drawHand(sprite,
      hintHand.x1 + (hintHand.x2 - hintHand.x1) * ease,
      hintHand.y1 + (hintHand.y2 - hintHand.y1) * ease
        + math.sin(now * 9) * 2,
      alpha, TUTORIAL.handScale)
  end

  -- The tutorial hand is also the pointer: pinched while a drag is active,
  -- open when the mouse is up. It is drawn inline at the end of s.draw.

  ---------------------------------------------------------------------------
  -- UI

  local function drawHUD()
    -- The HUD waits for the cover to clear, then slides down over the tent
    -- frame. Drawing it after the background keeps it on top of the frame.
    love.graphics.push()
    love.graphics.translate(0, -(1 - hudSlide) ^ 3 * HUD.slideDist)
    love.graphics.setColor(1, 1, 1, 1)
    draw.img(SCOREBOARD.art, SCOREBOARD.x, SCOREBOARD.y, nil, nil, 0, 0)
    printCentered(tostring(score), SCOREBOARD.scoreSize,
      SCOREBOARD.scoreX, SCOREBOARD.scoreY, { 0, 0, 0 })

    for i = 1, EGG_MAX do
      local ex = W - 62 - (EGG_MAX - i) * 30
      local wob = math.sin(now * 40 + i) * 3 * eggShake
      if i <= eggs then
        love.graphics.setColor(1, 1, 1, 1)
      else
        love.graphics.setColor(0.18, 0.16, 0.20, 0.42)
      end
      draw.img(EGG.art, ex, HUD.eggY + wob, HUD_EGG_W, HUD_EGG_H, 0.5, 0.5)
    end
    love.graphics.pop()
    love.graphics.setColor(1, 1, 1, 1)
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

    -- The result scroll drops in from above the window.
    local t = math.min(1, overTimer / RESULT.slideTime)
    local e = 1 - (1 - t) ^ 3
    local top = RESULT.top - (1 - e) * (RESULT.h + RESULT.top)
    love.graphics.setColor(1, 1, 1, 1)
    draw.img(RESULT.art, W / 2, top + RESULT.h / 2, RESULT_W, RESULT.h)
    printCentered(tostring(score), RESULT.scoreSize, W / 2,
      top + RESULT.h * RESULT.scoreFrac, { 0, 0, 0 })
    if overTimer > 0.55 then
      love.graphics.setColor(0.93, 0.93, 0.93, 1)
      confirmBtn:draw()
    end
  end

  local function drawMiniPerformer(x, y, scale, outfitIndex)
    love.graphics.push()
    love.graphics.translate(x, y)
    love.graphics.scale(scale)
    drawPerformer({ x = 0, y = 0, r = KINDS.performer.r,
      outfitIndex = outfitIndex or 1,
      lean = 0, angle = 0, seed = 0, fatigueTime = 0, dizzyTime = 0,
      held = false })
    love.graphics.pop()
  end

  local function drawMiniProp(kind, x, y, scale, tint)
    local def = KINDS[kind]
    love.graphics.push()
    love.graphics.translate(x, y)
    love.graphics.scale(scale)
    drawProp({ kind = kind, x = 0, y = 0, r = def.r, w = def.w, h = def.h,
      angle = 0 }, tint)
    love.graphics.pop()
  end

  local function drawMiniBall(x, y, scale, tint)
    drawMiniProp('ball', x, y, scale, tint)
  end

  local function drawMiniCrate(x, y, scale, tint)
    drawMiniProp('bigcrate', x, y, scale, tint)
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

    -- The artwork itself carries the outfit color; uncolored wishes use the
    -- default outfit and composite support actors use another one.
    local accent = r.colorIndex or 1
    local support = accent % OUTFIT_COUNT + 1
    local support2 = support % OUTFIT_COUNT + 1

    if r.kind == 'color' then
      drawMiniPerformer(0, 6, 0.60, accent)
    elseif r.kind == 'ball' then
      drawMiniBall(0, 16, 0.40, REQUEST.blackOutfit)
      drawMiniPerformer(0, -6, 0.45, accent)
    elseif r.kind == 'high' then
      drawMiniCrate(0, 16, 0.29, REQUEST.blackOutfit)
      drawMiniPerformer(0, -13, 0.44, accent)
      love.graphics.setColor(1, 0.82, 0.32, 0.95)
      love.graphics.setLineWidth(2.5)
      love.graphics.line(-19, 6, -19, -5)
      love.graphics.line(-19, -5, -24, 1)
      love.graphics.line(-19, -5, -14, 1)
    elseif r.kind == 'higher' then
      drawMiniCrate(0, 20, 0.18, REQUEST.blackOutfit)
      drawMiniCrate(0, -2.32, 0.18, REQUEST.blackOutfit)
      drawMiniPerformer(0, -21, 0.27, accent)
      love.graphics.setColor(1, 0.82, 0.32, 0.95)
      love.graphics.setLineWidth(2.5)
      love.graphics.line(-19, 9, -19, -3)
      love.graphics.line(-19, -3, -24, 3)
      love.graphics.line(-19, -3, -14, 3)
    elseif r.kind == 'duo' then
      drawMiniPerformer(-12, 8, 0.46, accent)
      drawMiniPerformer(12, 8, 0.46, support)
    elseif r.kind == 'stack2' then
      drawMiniPerformer(0, 11, 0.45, support)
      drawMiniPerformer(0, -11, 0.45, accent)
    elseif r.kind == 'stack3' then
      drawMiniPerformer(0, 16, 0.34, support)
      drawMiniPerformer(0, 0, 0.34, support2)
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

      if r.unmet then
        -- The old picture shrinks as the egg takes its place, then the egg
        -- leaves through the top of the bubble.
        local p = clamp(1 - r.unmetTimer / REQUEST.unmetMorph, 0, 1)
        local ease = p * p * (3 - 2 * p)
        love.graphics.push()
        local iconScale = 1 - 0.82 * ease
        love.graphics.scale(iconScale, iconScale)
        drawRequestIcon(r, 0, 1)
        love.graphics.pop()

        local eggH = REQUEST.unmetEggHeight * (0.2 + 0.8 * ease)
        local eggW = eggH * EGG_ART_W / EGG_ART_H
        love.graphics.setColor(1, 1, 1, math.min(1, p * 3))
        draw.img(EGG.art, 0, 1, eggW, eggH, 0.5, 0.5, 0)
      else
        drawRequestIcon(r, 0, 1)
      end

      love.graphics.pop()
    end
  end

  local function drawRules()
    if rules == nil then return end
    local p = clamp(rules.t / RULES.slideTime, 0, 1)
    local e = 1 - (1 - p) ^ 3
    local offset = -(1 - e) * RULES.h
    local dim = RULES.dim * math.min(1, rules.t / RULES.dimIn)
    if dim > 0 then
      love.graphics.setColor(0, 0, 0, dim)
      love.graphics.rectangle('fill', 0, 0, W, H)
    end
    love.graphics.push()
    love.graphics.translate(0, offset)
    love.graphics.setColor(1, 1, 1, 1)
    draw.img(RULES.art, W / 2, RULES.y, RULES_W, RULES.h)
    closeBtn:draw()
    love.graphics.pop()
  end

  s.drawGameContent = function ()
    drawBackground()
    drawSplats()
    drawObjects()
    drawSpots()
    for i = 1, #stagehands do drawStagehand(stagehands[i]) end
    drawEggShots()
    drawRequestBubbles()
    drawHintHand()
    if state ~= 'title' then drawHUD() end
    drawFloats()

    -- The cover sits above the show and is framed out once it slides away.
    if coverVisible() then
      drawCover()
    end

    if state == 'over' then drawOver() end
    if tutorial and tutorial.phase == 'rules' then drawRules() end
    if blackFade > 0 then
      love.graphics.setColor(0, 0, 0, blackFade)
      love.graphics.rectangle('fill', 0, 0, W, H)
    end
  end

  -- The overlay owns the pause screen and its mask; the scene only freezes
  -- while it reports blocking and asks it to draw the frozen frame.
  s.pause = Pause({ drawGame = s.drawGameContent, pointer = pointer })

  s.drawCursor = function ()
    if not director.cursor_visible() then return end
    local sprite = dragging and CURSOR.grab or CURSOR.open
    local iw, ih = draw.get(sprite):getDimensions()
    love.graphics.setColor(1, 1, 1, 1)
    draw.img(sprite, pointer.x, pointer.y,
      iw * CURSOR.scale, ih * CURSOR.scale, CURSOR.hotX, CURSOR.hotY)
  end

  ---------------------------------------------------------------------------
  -- Scene callbacks

  -- The drawing is taller than the body circle, so accept clicks on its head
  -- and feet too; the grab height picks the matching drag pose.
  local function performerHit(o, x, y)
    -- A collapsed pose has several fitted fixtures; test them all so the whole
    -- drawn body stays grabbable.
    for i = 1, #o.fixtures do
      if o.fixtures[i]:testPoint(x, y) then return true end
    end
    local artH = o.strongman and STRONGMAN_ART_H or PERFORMER_ART_H
    -- The collider radius already carries the entity scale, so the art-wide
    -- margin must not apply that factor a second time.
    local halfW = o.strongman and math.max(o.r * 1.15, STRONGMAN_ART_W / 2)
      or o.r * 1.15
    return x >= o.x - halfW and x <= o.x + halfW
      and y >= o.y + o.r - artH and y <= o.y + o.r
  end

  s.press = function (x, y)
    pointer.x, pointer.y = x, y
    if s.pause.blocking() then
      s.pause.press(x, y)
      return
    end
    if state == 'playing' and not coverVisible() and blackDir == 0
      and not (tutorial and tutorial.phase == 'rules')
      and not dragging and s.pause.buttonHit(x, y) then
      s.pause.open()
      return
    end
    if state == 'title' then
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
      if o.kind == 'performer' and not o.held and not o.eggFx
        and performerHit(o, x, y) then
        print('[circus] grab ' .. o.kind)
        beginDrag(o, x, y)
        return
      end
    end
    for i = #objects, 1, -1 do
      local o = objects[i]
      local def = KINDS[o.kind]
      if o.kind ~= 'performer' and not o.held
        and not def.static and def.draggable ~= false then
        local hit = false
        for j = 1, #o.fixtures do
          if o.fixtures[j]:testPoint(x, y) then
            hit = true
            break
          end
        end
        if not hit and def.grabBounds then
          -- The seesaw art has an open arch, so accept its whole outline as
          -- a grab handle while keeping the collider faithful to the art.
          local lx, ly = o.body:getLocalPoint(x, y)
          hit = math.abs(lx) <= o.w / 2 and math.abs(ly) <= o.h / 2
        end
        if hit then
          print('[circus] grab ' .. o.kind)
          beginDrag(o, x, y)
          return
        end
      end
    end
  end

  s.hover = function (x, y)
    pointer.x, pointer.y = x, y
  end

  s.move = function (x, y)
    pointer.x, pointer.y = x, y
    if s.pause.blocking() then return end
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
    pointer.x, pointer.y = x, y
    if s.pause.blocking() then
      s.pause.release(x, y)
      return
    end
    if state == 'title' then
      startGame(true)
      return
    end
    if state == 'over' then
      confirmBtn.release(x, y)
      return
    end
    if tutorial and tutorial.phase == 'rules' then
      closeBtn.release(x, y)
      return
    end
    if state == 'playing' and dragging then
      local o = dragging.obj
      local offer = dragging.offer
      if offer then placeOffer(x, y) end
      finishDrag()
      -- A rider dropped over the strongman's back snaps to the top of his
      -- drawing; the collider can otherwise leave them stuck behind him.
      if not offer and o.kind == 'performer'
        and not (o.riding or o.held or o.dizzyTime > 0 or isTiredForMount(o))
        and o.mountCooldown == 0 then
        for i = 1, #objects do
          local b = objects[i]
          if b ~= o and b.strongman and not b.held and b.rider == nil
            and not isDizzy(b) and not isTiredForMount(b)
            and overStrongmanBack(o, b, x, y) then
            mountRider(o, b, true)
            print('[circus] performer sticks to the strongman')
            break
          end
        end
      end
    end
  end



  s.update = function ()
    -- Pausing freezes the whole simulation, including the cosmetic timers, so
    -- the captured frame is exactly what the player returns to.
    if s.pause.blocking() then
      s.pause.update(STEP)
      return
    end
    now = now + STEP

    -- Fade through black between the rules screen and the next show.
    if blackDir ~= 0 then
      blackFade = clamp(blackFade + blackDir * STEP * 2 / RULES.fadeTime, 0, 1)
      if blackDir > 0 and blackFade >= 1 then
        finishTutorial()
        blackDir = -1
      elseif blackDir < 0 and blackFade <= 0 then
        blackDir = 0
      end
    end

    updateHintHand()
    eggShake = math.max(0, eggShake - STEP * CFG.eggs.shakeRecovery)
    updateFloats(STEP)
    updateEggEffects(STEP)

    if state == 'playing' then
      updatePlaying(STEP)
    elseif state == 'ending' then
      if endingTimer then
        endingTimer = endingTimer - STEP
        if endingTimer <= 0 then triggerGameOver() end
      end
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
    if s.pause.blocking() then
      s.pause.draw(score, s.sessionTime)
      s.drawCursor()
      return
    end
    s.drawGameContent()
    if state == 'playing' and not coverVisible()
      and not (tutorial and tutorial.phase == 'rules') then
      s.pause.drawButton()
    end
    s.drawCursor()
  end

  s.destroy = function ()
    s.pause.destroy()
    love.mouse.setVisible(true)
  end

  return s
end
