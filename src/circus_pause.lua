-- Pause overlay for the circus.
-- Opening it freezes the show: the scene stops stepping and hands its current
-- frame to this module, which dissolves it to black and white through a
-- particle mask, shows the session stats, and offers a placeholder manual and
-- a resume button. Resuming plays the same mask backwards.
--
-- The overlay lives in its own module so the scene's factory stays under Lua's
-- 200-local limit.

local draw = require 'utils/draw'
local CFG = require 'circus_config'

local W, H = W, H

local DIZZY_ART = string.format(CFG.performer.art.poses.dizzy, 1)

local PAUSE = {
  maskTime = 0.55,
  button = { x = W - 38, y = 38, r = 20 },
  titleY = 148,
  cardY = 232, cardW = 152, cardH = 94,
  book = { x = W / 2 - 80, y = 352, w = 160, h = 146 },
  cont = { x = W / 2 - 150, y = 574, w = 300, h = 64 },
}
local MANUAL = { x = 110, y = 56, w = 1060, h = 608 }

-- Placeholder pages: rectangles stand in for the missing illustrations, the
-- long bars for body copy.
local PAGES = {
  {
    title = 'THE SPOTLIGHT',
    art = {
      { 40, 124, 430, 196 },
      { 40, 340, 202, 122 },
      { 268, 340, 202, 122 },
    },
    text = {
      { 500, 128, 500, 18 }, { 500, 158, 460, 18 },
      { 500, 188, 500, 18 }, { 500, 218, 420, 18 },
      { 500, 262, 500, 18 }, { 500, 292, 470, 18 },
      { 500, 322, 500, 18 }, { 500, 352, 440, 18 },
      { 500, 396, 500, 18 }, { 500, 426, 460, 18 },
      { 500, 456, 500, 18 },
      { 40, 486, 430, 14 }, { 40, 510, 390, 14 },
      { 40, 534, 420, 14 },
    },
  },
  {
    title = 'PERFORMERS & PROPS',
    art = {
      { 40, 124, 300, 168 },
      { 360, 124, 300, 168 },
      { 680, 124, 300, 168 },
    },
    text = {
      { 40, 310, 300, 16 }, { 40, 336, 262, 16 }, { 40, 362, 300, 16 },
      { 40, 388, 236, 16 }, { 40, 414, 286, 16 },
      { 360, 310, 300, 16 }, { 360, 336, 250, 16 }, { 360, 362, 300, 16 },
      { 360, 388, 222, 16 }, { 360, 414, 292, 16 },
      { 680, 310, 300, 16 }, { 680, 336, 274, 16 }, { 680, 362, 300, 16 },
      { 680, 388, 240, 16 }, { 680, 414, 284, 16 },
      { 40, 458, 940, 16 },
      { 40, 484, 880, 16 },
      { 40, 510, 920, 16 },
      { 40, 536, 760, 16 },
    },
  },
  {
    title = 'WISHES & SCORING',
    art = {
      { 40, 124, 470, 214 },
      { 40, 358, 470, 158 },
    },
    text = {
      { 548, 128, 452, 18 }, { 548, 158, 400, 18 },
      { 548, 188, 452, 18 }, { 548, 218, 430, 18 },
      { 548, 262, 452, 18 }, { 548, 292, 410, 18 },
      { 548, 322, 452, 18 }, { 548, 352, 360, 18 },
      { 548, 396, 452, 18 }, { 548, 426, 420, 18 },
      { 548, 456, 452, 18 }, { 548, 486, 386, 18 },
      { 40, 548, 470, 14 },
    },
  },
}

local CREAM = { 0.98, 0.92, 0.75 }
local GOLD = { 1.00, 0.82, 0.32 }
local INK = { 0.10, 0.09, 0.12 }

local function setColor(c, a)
  love.graphics.setColor(c[1], c[2], c[3], a or 1)
end

local function printCentered(str, size, x, y, color, alpha)
  local f = _G['global_font'](size)
  love.graphics.setFont(f)
  setColor(color, alpha)
  love.graphics.print(str, x - f:getWidth(str) / 2, y - f:getHeight() / 2)
end

local function pointInRect(x, y, rx, ry, rw, rh)
  return x >= rx and x <= rx + rw and y >= ry and y <= ry + rh
end

local function bookHit(x, y)
  local b = PAUSE.book
  return pointInRect(x, y, b.x, b.y, b.w, b.h)
end

local function continueHit(x, y)
  local b = PAUSE.cont
  return pointInRect(x, y, b.x, b.y, b.w, b.h)
end

local function manualPanelHit(x, y)
  return pointInRect(x, y, MANUAL.x, MANUAL.y, MANUAL.w, MANUAL.h)
end

local function arrowCenter(side)
  return MANUAL.x + MANUAL.w / 2 + (side == 'left' and -70 or 70),
    MANUAL.y + MANUAL.h - 30
end

local function arrowHit(x, y, side)
  local cx, cy = arrowCenter(side)
  local dx, dy = x - cx, y - cy
  return dx * dx + dy * dy <= 26 * 26
end

local function drawPlaceholderArt(x, y, w, h, a)
  love.graphics.setColor(0.15, 0.14, 0.18, 0.9 * a)
  love.graphics.rectangle('fill', x, y, w, h, 8)
  love.graphics.setColor(0.55, 0.50, 0.40, 0.45 * a)
  love.graphics.setLineWidth(2)
  love.graphics.rectangle('line', x, y, w, h, 8)
  local cx, cy = x + w / 2, y + h / 2
  love.graphics.setColor(0.60, 0.56, 0.45, 0.5 * a)
  love.graphics.rectangle('fill', cx - 30, cy - 26, 60, 52, 5)
  love.graphics.setColor(0.15, 0.14, 0.18, 0.9 * a)
  love.graphics.circle('fill', cx + 12, cy - 10, 8)
  love.graphics.polygon('fill', cx - 20, cy + 20, cx - 2, cy - 2,
    cx + 16, cy + 20)
  love.graphics.setColor(0.62, 0.58, 0.46, 0.55 * a)
  love.graphics.rectangle('fill', x + 16, y + h - 30,
    math.min(120, w - 32), 10, 5)
end

local function drawPlaceholderText(x, y, w, h, a)
  love.graphics.setColor(0.66, 0.62, 0.52, 0.55 * a)
  love.graphics.rectangle('fill', x, y, w, h, h / 2)
end

local function drawArrow(cx, cy, side, enabled, a)
  local alpha = enabled and 0.95 * a or 0.30 * a
  love.graphics.setColor(0.10, 0.09, 0.13, 0.85 * a)
  love.graphics.circle('fill', cx, cy, 18)
  setColor(GOLD, alpha)
  love.graphics.setLineWidth(2)
  love.graphics.circle('line', cx, cy, 18)
  if side == 'left' then
    love.graphics.polygon('fill', cx + 6, cy - 7, cx + 6, cy + 7, cx - 8, cy)
  else
    love.graphics.polygon('fill', cx - 6, cy - 7, cx - 6, cy + 7, cx + 8, cy)
  end
end

local function formatTime(t)
  local s = math.floor(t)
  return string.format('%02d:%02d', math.floor(s / 60), s % 60)
end

-- Particles dissolve the frozen show to black and white. Each screen cell
-- gets a random threshold from two hash scales, so the mask eats through the
-- picture in irregular specks; the reverse hands the same specks back.
local MASK_SHADER = [[
  extern number progress;
  extern number seed;
  extern vec2 size;

  number hash(vec2 p) {
    return fract(sin(dot(p, vec2(127.1, 311.7)) + seed) * 43758.5453123);
  }

  vec4 effect(vec4 color, Image tex, vec2 tc, vec2 sc) {
    vec4 c = Texel(tex, tc);
    vec2 px = tc * size;
    number r1 = hash(floor(px / 6.0));
    number r2 = hash(floor(px / 19.0) + 17.0);
    number order = r1 * 0.62 + r2 * 0.38;
    number t = clamp((progress * 1.3 - order) / 0.22, 0.0, 1.0);
    number gray = dot(c.rgb, vec3(0.299, 0.587, 0.114));
    vec3 rgb = mix(c.rgb, vec3(gray), t);
    number edge = 4.0 * t * (1.0 - t);
    return vec4(rgb + vec3(0.55, 0.52, 0.42) * edge * 0.35, c.a) * color;
  }
]]

return function (opts)
  local drawGame = opts.drawGame
  local pointer = opts.pointer
  local s = { capturing = false }

  local state = nil
  local t = 0
  local manual = false
  local page = 1
  local pressed = nil
  local snapshot = nil
  local shader = love.graphics.newShader(MASK_SHADER)

  local function progress()
    if state == nil then return 0 end
    local p = math.min(1, t / PAUSE.maskTime)
    if state == 'in' then return p end
    if state == 'out' then return 1 - p end
    return 1
  end

  -- The paused show is a still: capture it once, then dissolve the canvas
  -- instead of redrawing the whole stage every frame.
  local function capture()
    snapshot = love.graphics.newCanvas(W, H)
    love.graphics.push('all')
    love.graphics.origin()
    love.graphics.setCanvas(snapshot)
    love.graphics.setScissor()
    s.capturing = true
    drawGame()
    s.capturing = false
    love.graphics.setCanvas()
    love.graphics.pop()
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.setBlendMode('alpha')
  end

  local function drawBackdrop()
    local p = progress()
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.setBlendMode('alpha')
    love.graphics.setShader(shader)
    shader:send('progress', p)
    shader:send('seed', 7.31)
    shader:send('size', { W, H })
    draw(snapshot, W / 2, H / 2, W, H)
    love.graphics.setShader()
    love.graphics.setColor(0, 0, 0, 0.30 * p)
    love.graphics.rectangle('fill', 0, 0, W, H)
    love.graphics.setColor(1, 1, 1, 1)
  end

  local function drawStatCard(label, value, x, y, a)
    local w, h = PAUSE.cardW, PAUSE.cardH
    love.graphics.setColor(0.06, 0.05, 0.08, 0.55 * a)
    love.graphics.rectangle('fill', x, y, w, h, 12)
    setColor(GOLD, 0.55 * a)
    love.graphics.setLineWidth(1.5)
    love.graphics.rectangle('line', x, y, w, h, 12)
    printCentered(label, 16, x + w / 2, y + 24, CREAM, 0.7 * a)
    printCentered(value, 40, x + w / 2, y + 62, CREAM, a)
  end

  local function drawBookButton(a)
    local b = PAUSE.book
    local cx, cy = b.x + b.w / 2, b.y + b.h / 2
    local hover = bookHit(pointer.x, pointer.y)
    local s_ = hover and 1.04 or 1
    love.graphics.push()
    love.graphics.translate(cx, cy)
    love.graphics.scale(s_)
    love.graphics.setColor(0.06, 0.05, 0.08, 0.55 * a)
    love.graphics.rectangle('fill', -b.w / 2, -b.h / 2, b.w, b.h, 14)
    setColor(GOLD, 0.75 * a)
    love.graphics.setLineWidth(2)
    love.graphics.rectangle('line', -b.w / 2, -b.h / 2, b.w, b.h, 14)

    -- A dizzy regular performer doubles as the manual tile; the question mark
    -- is the only drawn UI on top of the sprite.
    local iw, ih = draw.get(DIZZY_ART):getDimensions()
    local ph = b.h * 0.66
    local pw = iw * ph / ih
    love.graphics.setColor(1, 1, 1, a)
    draw.img(DIZZY_ART, 0, b.h / 2 - 14, pw, ph, 0.5, 1)
    love.graphics.setColor(0.06, 0.05, 0.08, 0.95 * a)
    love.graphics.circle('fill', 40, -40, 20)
    setColor(GOLD, a)
    love.graphics.setLineWidth(2)
    love.graphics.circle('line', 40, -40, 20)
    printCentered('?', 30, 40, -40, GOLD, a)
    love.graphics.pop()
    printCentered('HOW TO PLAY', 20, cx, b.y + b.h + 22, CREAM, 0.9 * a)
  end

  local function drawContinueButton(a)
    local b = PAUSE.cont
    local cx, cy = b.x + b.w / 2, b.y + b.h / 2
    local hover = continueHit(pointer.x, pointer.y)
    local s_ = hover and 1.03 or 1
    love.graphics.push()
    love.graphics.translate(cx, cy)
    love.graphics.scale(s_)
    love.graphics.setColor(0.96, 0.91, 0.76, a)
    love.graphics.rectangle('fill', -b.w / 2, -b.h / 2, b.w, b.h, 12)
    setColor(GOLD, 0.9 * a)
    love.graphics.setLineWidth(2)
    love.graphics.rectangle('line', -b.w / 2, -b.h / 2, b.w, b.h, 12)
    printCentered('CONTINUE', 28, 0, 0, INK, a)
    love.graphics.pop()
  end

  local function drawScreen(score, sessionTime)
    local a = progress()
    printCentered('PAUSED', 64, W / 2, PAUSE.titleY, CREAM, a)
    setColor(GOLD, 0.5 * a)
    love.graphics.setLineWidth(2)
    love.graphics.line(W / 2 - 150, PAUSE.titleY + 44,
      W / 2 + 150, PAUSE.titleY + 44)
    drawStatCard('TIME', formatTime(sessionTime),
      W / 2 - PAUSE.cardW - 9, PAUSE.cardY, a)
    drawStatCard('SCORE', tostring(score), W / 2 + 9, PAUSE.cardY, a)
    drawBookButton(a)
    drawContinueButton(a)
  end

  local function drawManual()
    local a = progress()
    love.graphics.setColor(0, 0, 0, 0.25 * a)
    love.graphics.rectangle('fill', 0, 0, W, H)

    love.graphics.push()
    love.graphics.translate(MANUAL.x, MANUAL.y)
    love.graphics.setColor(0.09, 0.08, 0.11, 0.97 * a)
    love.graphics.rectangle('fill', 0, 0, MANUAL.w, MANUAL.h, 16)
    setColor(GOLD, 0.85 * a)
    love.graphics.setLineWidth(2)
    love.graphics.rectangle('line', 0, 0, MANUAL.w, MANUAL.h, 16)

    local title = _G['global_font'](34)
    love.graphics.setFont(title)
    setColor(CREAM, a)
    love.graphics.print('HOW TO PLAY', 40, 30)
    local pf = _G['global_font'](20)
    local label = page .. ' / ' .. #PAGES
    love.graphics.setFont(pf)
    setColor(GOLD, 0.85 * a)
    love.graphics.print(label, MANUAL.w - 40 - pf:getWidth(label), 40)

    setColor(GOLD, 0.35 * a)
    love.graphics.setLineWidth(1)
    love.graphics.line(40, 80, MANUAL.w - 40, 80)

    local sheet = PAGES[page]
    love.graphics.setFont(_G['global_font'](24))
    setColor(GOLD, 0.95 * a)
    love.graphics.print(sheet.title, 40, 94)
    for i = 1, #sheet.art do
      local q = sheet.art[i]
      drawPlaceholderArt(q[1], q[2], q[3], q[4], a)
    end
    for i = 1, #sheet.text do
      local q = sheet.text[i]
      drawPlaceholderText(q[1], q[2], q[3], q[4], a)
    end

    love.graphics.setFont(_G['global_font'](15))
    love.graphics.setColor(0.72, 0.68, 0.58, 0.65 * a)
    love.graphics.print('CLICK OUTSIDE TO CLOSE', 40, MANUAL.h - 40)
    local leftX, leftY = arrowCenter('left')
    local rightX, rightY = arrowCenter('right')
    drawArrow(leftX, leftY, 'left', page > 1, a)
    drawArrow(rightX, rightY, 'right', page < #PAGES, a)
    printCentered(label, 18, MANUAL.w / 2, leftY, CREAM, 0.8 * a)
    love.graphics.pop()
  end

  local function resume()
    if state ~= 'on' or manual then return end
    state, t = 'out', 0
    pressed = nil
    print('[circus] resumed')
  end

  function s.blocking()
    return state ~= nil
  end

  function s.open()
    if state ~= nil then return end
    state, t, manual, page, pressed = 'in', 0, false, 1, nil
    print('[circus] paused')
  end

  function s.update(dt)
    if state == nil then return end
    t = t + dt
    if state == 'in' then
      if t >= PAUSE.maskTime then state, t = 'on', 0 end
    elseif state == 'out' and t >= PAUSE.maskTime then
      if snapshot then snapshot:release() end
      snapshot = nil
      state = nil
    end
  end

  function s.draw(score, sessionTime)
    if state == nil then return end
    if snapshot == nil then capture() end
    drawBackdrop()
    if manual then drawManual() else drawScreen(score, sessionTime) end
  end

  function s.press(x, y)
    if state == nil then return end
    if state ~= 'on' then return end
    if manual then
      if arrowHit(x, y, 'left') then
        pressed = 'prev'
      elseif arrowHit(x, y, 'right') then
        pressed = 'next'
      else
        pressed = 'manual'
      end
    elseif bookHit(x, y) then
      pressed = 'book'
    elseif continueHit(x, y) then
      pressed = 'continue'
    end
  end

  function s.release(x, y)
    if state == nil then return end
    local hit = pressed
    pressed = nil
    if state ~= 'on' then return end
    if manual then
      if hit == 'prev' and arrowHit(x, y, 'left') then
        page = math.max(1, page - 1)
      elseif hit == 'next' and arrowHit(x, y, 'right') then
        page = math.min(#PAGES, page + 1)
      elseif hit == 'manual' and not manualPanelHit(x, y) then
        manual, page = false, 1
        print('[circus] manual closed')
      end
      return
    end
    if hit == 'continue' and continueHit(x, y) then
      resume()
    elseif hit == 'book' and bookHit(x, y) then
      manual, page = true, 1
      print('[circus] manual opened')
    end
  end

  function s.buttonHit(x, y)
    local b = PAUSE.button
    local dx, dy = x - b.x, y - b.y
    return dx * dx + dy * dy <= (b.r + 7) * (b.r + 7)
  end

  function s.drawButton()
    local b = PAUSE.button
    local dx, dy = pointer.x - b.x, pointer.y - b.y
    local hover = dx * dx + dy * dy <= (b.r + 7) * (b.r + 7)
    local k = hover and 1.10 or 1
    love.graphics.push()
    love.graphics.translate(b.x, b.y)
    love.graphics.scale(k)
    love.graphics.setColor(0.06, 0.05, 0.08, 0.62)
    love.graphics.circle('fill', 0, 0, b.r)
    setColor(GOLD, 0.95)
    love.graphics.setLineWidth(2)
    love.graphics.circle('line', 0, 0, b.r - 1)
    love.graphics.rectangle('fill', -6, -7, 4, 14, 1)
    love.graphics.rectangle('fill', 2, -7, 4, 14, 1)
    love.graphics.pop()
    love.graphics.setColor(1, 1, 1, 1)
  end

  function s.destroy()
    if snapshot then snapshot:release() end
    snapshot = nil
    state = nil
    shader:release()
  end

  return s
end
