-- Tunable data for the circus prototype.
-- Keep gameplay, timing and layout numbers here; scene_circus.lua holds logic.

local FLOOR_Y = 606
local BIG_CRATE_H = 124

return {
  -- Stage geometry ---------------------------------------------------------
  stage = { x = 32, y = 86, w = 1216, h = 614 },
  floorY = FLOOR_Y,
  play = { x1 = 190, y1 = 170, x2 = 1090, y2 = 640 },

  -- Backgrounds ------------------------------------------------------------
  -- The 1920x1080 art is stretched vertically (top-anchored) so the tent floor
  -- meets the physics floor and the audience sits behind the wish bubbles.
  background = {
    stretchY = 1.18,
    bright = 'bg',
    dark = 'bg-dark',
    -- The backdrop and frame keep the vertical stretch above. The title uses
    -- the bright art and the show fades to the dark one; cover pieces are laid
    -- out on the 1920x1080 design board at the screen's 16:9 scale and slide
    -- away when the show starts.
    cover = {
      title = 'cover-fg-title',
      juggler = 'cover-fg-juggler',
      signature = 'cover-fg-signature',
      titleY = 426 / 1080,
      jugglerX = 1020 / 1920,
      signatureX = 1865 / 1920,
      signatureY = 1010 / 1080,
      slideTime = 0.75,
    },
  },

  -- Rendering --------------------------------------------------------------
  -- Mipmapped (trilinear) art sampling: smoother edges and less shimmer when
  -- the large hand-drawn art is scaled down, at the cost of slightly softer
  -- ink on the smallest props. Off by default.
  render = {
    smoothSampling = true,
  },

  -- Physics ----------------------------------------------------------------
  physics = {
    -- Box2D works in metres; this many screen pixels make one metre.
    meter = 64,
    -- World gravity in px/s². Earth-like gravity at 64 px/m is 9.81 * 64.
    -- Raise it for heavier, snappier falls or lower it for floatier props;
    -- the Box2D world and the rider force limits follow this value.
    gravity = 9.81 * 64 * 1.5,
    velocityIterations = 12,
    positionIterations = 8,
    wall = { thickness = 40, inset = 20, friction = 1, restitution = 0.1 },
    surfaceNormalThreshold = 0.6,
  },
  kinds = {
    performer = { shape = 'circle', r = 24, density = 0.7,
      friction = 0.6, restitution = 0.05, linearDamping = 0.4 },
    -- The strongman counts as a performer, but his body is much wider/heavier.
    strongman = { shape = 'circle', r = 35, density = 1.1,
      friction = 0.6, restitution = 0.05, linearDamping = 0.4 },
    plank = { shape = 'rect', w = 132, h = 16, density = 0.4,
      friction = 1.1, restitution = 0.05, linearDamping = 0.2,
      art = 'props/plank' },
    -- The big crate reuses the old crate drawing.
    bigcrate = { shape = 'rect', w = 124, h = BIG_CRATE_H, density = 0.8,
      friction = 1.1, restitution = 0.05, linearDamping = 0.2,
      art = 'props/crate' },
    ball = { shape = 'circle', r = 28, density = 0.9,
      friction = 0.18, restitution = 0.82, linearDamping = 0.9,
      angularDamping = 0.9, art = 'props/ball' },
    -- The loose prop is drawn from this art at collider size. The held
    -- version lives in the combined performer art and is trimmed there.
    trumpet = { shape = 'rect', w = 58, h = 27, density = 0.35,
      friction = 0.8, restitution = 0.05, linearDamping = 0.3,
      art = 'props/trumpet' },
    -- The stool art is a seat on two visible legs, so the collider is a seat
    -- slab plus one bar per leg rather than a solid bounding box.
    bench = { shape = 'compound', w = 46, h = 60, density = 0.8,
      friction = 1.1, restitution = 0.05, linearDamping = 0.2,
      art = 'props/stool',
      parts = {
        { x = 0, y = -15.5, w = 42, h = 22.7 },
        { x = -15.3, y = 12.1, w = 8.3, h = 34.1 },
        { x = 15.3, y = 12.1, w = 8.3, h = 34.1 },
      } },
    -- An A-frame ladder: two angled legs with a small platform at the top.
    -- It stands on its own but can be picked up by any part of its outline.
    ladder = { shape = 'compound', w = 112, h = 142, density = 1,
      friction = 1.1, restitution = 0.05, linearDamping = 0.2,
      angularDamping = 0.4, art = 'props/ladder', grabBounds = true,
      parts = {
        { x = 0, y = -66.7, w = 24, h = 9 },
        { x = -22.95, y = 0, w = 8, h = 149.2, angle = 0.312 },
        { x = 22.95, y = 0, w = 8, h = 149.2, angle = -0.312 },
      } },
    -- The base is a heavy stand that can rotate freely; the plank is hinged
    -- at the bolt and its center of mass sits on that bolt so the empty board
    -- stays level. The bolt/hole art is slightly off the image centre, so the
    -- joint offsets below align the two drawings when the board is level.
    seesawbase = { shape = 'compound', w = 120, h = 66, density = 3,
      friction = 1.1, restitution = 0.05, linearDamping = 0.2,
      art = 'props/seesaw-base',
      pivotX = -4, pivotY = -20.9, grabBounds = true,
      parts = {
        { x = 0, y = 27.7, w = 112.8, h = 10.6 },
        { x = 0, y = -20, w = 30, h = 22 },
        { x = -21.6, y = -3.3, w = 13.2, h = 73.4, angle = 0.628 },
        { x = 21.6, y = -3.3, w = 13.2, h = 73.4, angle = -0.628 },
      } },
    seesawplank = { shape = 'rect', w = 216, h = 32, density = 0.6,
      friction = 1.1, restitution = 0.05, linearDamping = 0.2,
      draggable = false, art = 'props/seesaw-plank',
      anchorX = 5.5, anchorY = 6.5, centerX = 5.5, centerY = 6.5,
      -- A hard stop keeps the board from flipping over.
      limit = math.rad(30) },
  },

  -- Per-entity scale --------------------------------------------------------
  -- One factor per physical object. It scales the drawing, every collider
  -- shape and the body mass together: lengths (radius, box, compound parts,
  -- joint anchors) multiply by s, the drawing is drawn at the same s, and
  -- because density is unchanged the mass follows the collider area (s²).
  -- This applies wherever the object appears: on stage, in a stagehand's
  -- bubble and in an audience wish icon. 1.00 is the authored size; the 1.30
  -- actor default keeps their previous 30% enlargement, now physical as well.
  scale = {
    performer = 1.30,
    -- The strongman is another 30% larger than the actor default, so his
    -- drawing and collider both grow together.
    strongman = 1.30 * 1.30,
    bigcrate = 1.00,
    ball = 1.00,
    plank = 1.00,
    trumpet = 1.00,
    bench = 1.00,
    ladder = 1.00,
    seesawbase = 1.00,
    seesawplank = 1.00,
  },

  -- Drag -------------------------------------------------------------------
  drag = {
    targetRange = 16,
    angularDamping = 2,
    jointFrequency = 32,
    jointDamping = 1,
    -- Mouse-joint force cap in newtons, shared by every body. It does not
    -- scale with mass, so heavy props accelerate less than light ones.
    maxForce = 7200,
  },

  -- Pointer ----------------------------------------------------------------
  -- The tutorial hand doubles as the in-game pointer: pinched while dragging,
  -- open otherwise. The hotspot is the pinch point in the sprite.
  cursor = {
    grab = 'hand-grab',
    open = 'hand-open',
    scale = 0.65,
    hotX = 0.28,
    hotY = 0.33,
  },

  -- Performers -------------------------------------------------------------
  performer = {
    -- Every outfit has its own complete sprite set, selected by this index.
    outfits = 4,
    selfRightFrequency = 5,
    selfRightDamping = 0.8,
    -- Scoring costs this many spotlight intervals of fatigue. It uses the
    -- current interval, so fatigue shortens as the show speeds up.
    fatigueIntervalMultiplier = 2.4,
    dizzyTime = 8,
    dizzyImpactSpeed = 720,
    -- Poses share one scale so the drawings keep their relative sizes.
    art = {
      -- Base on-screen height of the standing drawing, before entity scale.
      -- Deriving the scale from the image keeps the actor the same size when
      -- the artwork is replaced.
      height = 72,
      performTime = 1.2,
      -- The outfit index fills in the first %d placeholder.
      poses = {
        ord = 'props/performer-%d-ord',
        dragUpper = 'props/performer-%d-drag-1',
        dragLower = 'props/performer-%d-drag-2',
        perform = 'props/performer-%d-perform',
        tired1 = 'props/performer-%d-tired-1',
        tired2 = 'props/performer-%d-tired-2',
        dizzy = 'props/performer-%d-dizzy',
      },
      -- Combined drawing used for the perform pose while holding the
      -- trumpet. Its body sits on the right, so anchor near the feet there.
      trumpet = {
        art = 'props/trumpet-performer-%d',
        anchorX = 0.734,
        -- Drawn at this fraction of the standing actor's size.
        scale = 0.8,
      },
    },
    -- The strongman is a performer with one fixed look, so he has no outfit
    -- color. His poses share a single scale derived from the standing art.
    strongman = {
      -- The big guy is too heavy to stun: impacts, topples and being set down
      -- never make him dizzy (fatigue after performing still applies).
      immuneToDizzy = true,
      -- The standing drawing is the collider (props rest against its edges),
      -- and more bands follow the silhouette more closely.
      bodyBands = 16,
      -- He performs twice before tiring, and then stays tired twice as long
      -- as a regular actor.
      performancesToTire = 2,
      fatigueMultiplier = 2,
      art = {
        height = 111,
        poses = {
          ord = 'props/strongman-ord',
          dragUpper = 'props/strongman-drag',
          dragLower = 'props/strongman-drag',
          perform = 'props/strongman-perform',
          tired1 = 'props/strongman-tied',
          tired2 = 'props/strongman-tied',
          dizzy = 'props/strongman-tied',
        },
        trumpet = {
          art = 'props/trumpet-strongman',
          anchorX = 0.82,
          -- The strongman keeps his full-size playing drawing.
          scale = 1.0,
        },
      },
    },
    balance = {
      speedLimit = 200,
      braking = 8,
      swayForce = 15,
      swayFrequency = 1.8,
      swayOffset = 2,
      slipOffset = 0.018,
      rideOffsetLimit = 5,
      leanSway = 0.20,
      leanSlip = 0.0014,
      leanLimit = 0.25,
      leanFollow = 12,
    },
    heldLean = {
      velocity = 0.00065,
      pull = 0.006,
      limit = 0.18,
      follow = 9,
    },
    topple = {
      lean = 0.9,
      impulseX = 105,
      impulseY = 60,
    },
    mount = {
      dxFactor = 0.65,
      gap = 3,
      jointFrequency = 0.25,
      rideMaxForceGravity = 3,
      -- A rider that leaves a support cannot re-mount immediately. This also
      -- stops a heavy rider and a light support from pumping energy by
      -- repeatedly mounting and breaking apart.
      remountDelay = 0.6,
      -- How far the seat may drift from the rider, in rider radii, before the
      -- ride breaks. A little slack lets the joint catch a falling rider.
      slipFactor = 1.5,
      -- Ignore the balance speed limit this long after mounting, so the
      -- initial joint correction does not immediately topple the rider.
      settleTime = 0.3,
      -- A performer dropped near the top of a ladder sticks to it, the same
      -- way one dropped on a ball starts riding. Reach is in performer radii
      -- horizontally and in ladder heights vertically.
      ladderReachX = 1.25,
      ladderReachY = 0.22,
      ladderSlip = 1.5,
    },
    -- A tired performer collapses, so the standing circle no longer matches
    -- the drawing. Each exhausted drawing gets its own collider, fitted to the
    -- opaque silhouette as a few horizontal bands (see scene_circus). Several
    -- tired drawings therefore mean several colliders.
    tiredCollider = {
      bands = 4,
      alphaThreshold = 0.05,
    },
  },

  score = {
    highMultiplier = 2,
    ridingMultiplier = 2,
    trumpetMultiplier = 2,
  },

  eggs = {
    max = 5,
    shakeRecovery = 2.2,
    -- Rotten eggs are thrown from the audience and stick to the tent wall.
    art = 'props/egg',
    artHeight = 46,
    splatArt = {
      'props/egg-splat-1',
      'props/egg-splat-2',
      'props/egg-splat-3',
    },
    -- Longest side of a splat, before its small random size variation.
    splatSize = 90,
    -- The wall stains dry out over one second and ignore spotlights.
    splatDark = 0.34,
    darkenTime = 1.0,
    -- Wait this long after the fifth egg splats before showing the result.
    overDelay = 1.0,
    flightTime = { 0.85, 1.15 },
    flightArc = 320,
    -- An egg released by an unmet wish starts at the bubble and only needs a
    -- small hop up to the tent wall.
    bubbleArc = 130,
    flightSpin = 6.5,
    launchJitterX = 180,
    targetJitterX = 70,
    targetJitterY = 40,
    targetTop = 250,
    targetBottom = 500,
    targetMarginX = 70,
  },

  -- Stagehand bubbles ------------------------------------------------------
  stagehand = {
    max = 2,
    life = 30,
    -- Keep the average arrival at one every 20 s; the first one comes early
    -- so the opening show fills its stage sooner.
    spawnMin = 16,
    spawnMax = 24,
    retry = 2.5,
    initialTimer = 4,
    enterTime = 0.55,
    enterSlide = 280,
    leaveTime = 0.6,
    leaveSlide = 110,
    previewScale = 0.9,
    -- Cap large props so they stay inside the speech bubble.
    previewMaxWidth = 108,
    previewMaxHeight = 100,
    previewYOffset = -8,
    bubbleReach = 60,
    -- The stagehands are sprites from a 1920x1080 art board. The right
    -- sprite is anchored by its bottom-right corner; the left one mirrors it.
    art = {
      canvas = 1920,
      canvasH = 1080,
      width = 360,
      height = 600,
      rightX = 1876,
      bottomY = 806,
      bubbleX = 137.5,
      bubbleY = 148,
    },
    propWeights = {
      { 'performer', 30 },
      -- The strongman is rare: half the old rate.
      { 'strongman', 5 },
      { 'ball', 9 },
      { 'plank', 8 },
      { 'bigcrate', 20 },
      { 'bench', 10 },
      -- The opening props are random, so a show can start without a trumpet;
      -- the stagehands keep one reachable for the trumpet wishes.
      { 'trumpet', 5 },
    },
  },

  -- Tutorial ---------------------------------------------------------------
  tutorial = {
    startDelay = 1,
    -- Relative size of the 100x132 hint hand sprites.
    handScale = 0.65,
    -- Wait for the hint moment to settle before the hand appears.
    handDelay = 0.5,
    handFadeIn = 0.6,
    handFadeOut = 0.22,
    wait = 2,
    warn = 5,
    freezeAt = 3,
    resultDelay = 3,
    drop = { x = 640, y = FLOOR_Y - 30 },
    spotRadius = 106,
    spotYOffset = 60,
    xMargin = 20,
    nearMin = 0.62,
    nearMax = 0.80,
    farMin = 0.20,
    farMax = 0.38,
  },

  -- Spotlight --------------------------------------------------------------
  spotlight = {
    firstDelay = 3.2,
    baseInterval = 9.3,
    rampTime = 120,
    maxFrequencyMultiplier = 2,
    -- Spawn gaps jitter around the ramped interval without changing its mean,
    -- so the average density is untouched but the rhythm is irregular.
    intervalJitter = { 0.62, 1.38 },
    warn = 8.0,
    onDuration = 0.9,
    fadeDuration = 0.4,
    highChance = 0.35,
    normalRadius = 106,
    highRadius = 80,
    -- One spawn in three is a big follow spot: twice the radius, and so twice
    -- the circumference. Its warning animation is scaled to match the pool,
    -- and it only appears while at least five performers are on stage.
    bigChance = 0.3,
    bigScale = 2,
    -- High spots only appear in the upper part of the stage.
    highYMax = 420,
    -- Keep live spotlight centers at least this fraction of the stage width apart.
    minSeparationFactor = 0.25,
    -- A spot centre only has to sit inside the stage collision box; the pool
    -- itself may hang over the walls.
    positionTries = 40,
    positionGridStep = 24,
    retryDelay = 0.5,
    -- Sometimes the next spot re-hits roughly where the previous one was.
    nearLastChance = 0.3,
    nearLastOffset = 90,
    light = { 1.00, 0.93, 0.60 },
    -- The show sits on the dark backdrop; spots reveal the bright tent art.
    -- Warning hints start faint and reach these values at the end of their
    -- countdown. The heavy early blur spreads the light thin, so the start
    -- values are brighter than a crisp hint would need.
    hintRevealAlpha = 0.42,
    hintRevealStartAlpha = 0.32,
    hintTintAlpha = 0.14,
    hintTintStartAlpha = 0.10,
    -- Warm yellow wash over the lit area.
    filter = { 1.00, 0.82, 0.30 },
    filterConeAlpha = 0.06,
    filterCircleAlpha = 0.10,
    hint = {
      -- Damped Lissajous follow-spot hints: each light sweeps a harmonic path
      -- while the envelope contracts the whole pattern onto the spot. The
      -- light pool blooms from a small point to the final radius, with a
      -- decaying focus-hunt wobble. Both the contraction and the blur clear
      -- slow-then-fast, so the hints keep their swing and their softness for
      -- most of the warning, then snap into focus.
      ax = 100, ay = 40,
      fx = 1.2, frequencyStep = 0.25,
      -- Amplitude and blur decay as 1 - p^easePower (slow start, fast finish).
      easePower = 2.2,
      growStart = 0.25,
      breath = 0.10, breathCycles = 1.8,
      join = 3.0,
      -- Starting gaussian sigma in screen pixels; it reaches zero exactly when
      -- the light enters the judging state.
      blurMax = 30,
      spread = { theta = 0.18, frequency = 0.08, axis = 0.08,
        breath = 0.25, breathFrequency = 0.15 },
      fourth = {
        speed = 1.3,
        ratio = 2.5,
        axisScale = 1.25,
        spread = { theta = 0.5, frequency = 0.15, axis = 0.25,
          breath = 0.4, breathFrequency = 0.3 },
      },
    },
  },

  -- Audience wishes --------------------------------------------------------
  request = {
    max = 5,
    y = 646,
    rx = 44,
    ry = 35,
    slots = { 190, 415, 640, 865, 1090 },
    slotOrder = { 3, 2, 4, 1, 5 },
    weights = {
      { 'color', 0.5 },
      { 'ball', 0.5 },
      { 'high', 0.5 },
      { 'higher', 0.1 },
      { 'duo', 0.5 },
      { 'stack2', 0.25 },
      { 'stack3', 0.1 },
    },
    colorChance = 0.25,
    trumpetChance = 0.125,
    -- Both heights are in big-crate units and follow scale.bigcrate.
    highHeight = BIG_CRATE_H,
    higherHeight = BIG_CRATE_H * 2,
    delayStart = 15,
    delayEnd = 10,
    rampTime = 120,
    spawnIn = 0.3,
    fadeOut = 0.4,
    retryDelay = 1,
    maxRolls = 30,
    blackOutfit = { 0.10, 0.10, 0.11 },
    yayOffset = 52,
    yaySize = 20,
    -- An unmet wish's icon turns into an egg, waits this long, then the egg
    -- flies out of the bubble. The slot refills this long after the launch.
    unmetMorph = 1.0,
    unmetRespawn = 2.0,
    unmetEggHeight = 42,
  },

  -- Trumpet prop and pickup behaviour --------------------------------------
  trumpet = {
    pickupCooldown = 0.4,
    dropOffset = 56,
    dropYOffset = -8,
    carryX = 15,
    carryY = -20,
    carryScale = 0.54,
  },

  -- Colors ----------------------------------------------------------------
  colors = {
    gold = { 1.00, 0.79, 0.30 },
    egg = { 0.68, 0.80, 0.38 },
    mint = { 0.68, 1.00, 0.84 },
    white = { 0.93, 0.93, 0.93 },
    gray = { 0.60, 0.60, 0.62 },
    blue = { 0.40, 0.70, 1.00 },
  },
  -- Opening arrangement ----------------------------------------------------
  -- The actor is the only fixed piece of the opening stage. Everything else
  -- is drawn at random from `weights`: a few props set down on the floor or
  -- stacked on one another. The seesaw is a composite (its x is all the
  -- special spawner needs), so it always stands on the floor.
  opening = {
    performerX = 798,
    minProps = 1,
    maxProps = 3,
    -- Chance that a prop is stacked instead of placed on the floor.
    stackChance = 0.45,
    -- Sideways jitter of a stacked prop around the prop below it.
    stackOffset = 10,
    -- Small air gap so stacked bodies settle instead of starting inside.
    gap = 3,
    tries = 24,
    -- The props that can appear. A stacked prop needs a base at least as
    -- wide as itself, so balls and trumpets only ever sit on the floor.
    weights = {
      { 'bigcrate', 22 },
      { 'plank', 18 },
      { 'ball', 16 },
      { 'bench', 12 },
      { 'ladder', 10 },
      { 'trumpet', 10 },
      { 'seesaw', 8 },
    },
  },
}
