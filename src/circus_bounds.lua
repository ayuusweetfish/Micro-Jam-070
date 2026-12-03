-- Playable bounds fitted to the tent art.
-- The lower stage keeps the authored rectangle (floor + vertical side walls,
-- which already line up with the artwork). Above its shoulder the collision
-- follows the tent roof: the background is scanned for where the roof edge
-- leaves the sky, and the cap becomes a trapezoid that is narrower at the top.
-- Spotlights may be placed anywhere inside this shape.

local draw = require 'utils/draw'
local CFG = require 'circus_config'

local W, H = W, H
local PLAY = CFG.play
local FLOOR_Y = CFG.floorY
local WALL = CFG.physics.wall
local BG_H = H * CFG.background.stretchY

local CX, CY = W / 2, 350

local function clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

-- Scan the top rows of the dark backdrop for the roof edge. The tent is the
-- part that differs from the flat sky colour at the image corner.
local function fitRoof()
  local fallback = { x1 = 256, x2 = 1026, y = 36 }
  local data = draw.data(CFG.background.dark)
  if data == nil then return fallback end
  local iw, ih = data:getDimensions()
  local sx, sy = W / iw, BG_H / ih
  local r0, g0, b0 = data:getPixel(0, 0)
  local threshold = 0.045
  local shoulder = math.min(ih - 1, math.ceil(PLAY.y1 / sy) + 4)

  for y = 0, shoulder, 2 do
    local first, last, count
    for x = 0, iw - 1, 4 do
      local r, g, b = data:getPixel(x, y)
      local dr, dg, db = r - r0, g - g0, b - b0
      if dr * dr + dg * dg + db * db > threshold * threshold then
        if first == nil then first = x end
        last = x
        count = (count or 0) + 1
      end
    end
    -- The first row with a wide run is the roof's top outline; rows above it
    -- are sky (the roof edge is slightly arched, so a few stray pixels first).
    if count and count > 150 and last - first > 600 then
      local x1 = first * sx
      local x2 = last * sx
      -- Never let the cap overhang the authored lower walls, and keep it
      -- usefully wide.
      x1 = math.max(x1, PLAY.x1 + 8)
      x2 = math.min(x2, PLAY.x2 - 8)
      if x2 - x1 < 240 then return fallback end
      return {
        x1 = x1, x2 = x2,
        y = clamp(y * sy, 16, PLAY.y1 - 40),
      }
    end
  end
  return fallback
end

local roof = fitRoof()
local X1, X2 = PLAY.x1, PLAY.x2
local SHOULDER = PLAY.y1
local TOP_Y = roof.y
local TOP_X1, TOP_X2 = roof.x1, roof.x2
print(string.format(
  '[circus] tent bounds: floor=%.0f sides=%.0f..%.0f roof=%.0f..%.0f at y=%.0f',
  FLOOR_Y, X1, X2, TOP_X1, TOP_X2, TOP_Y))

local function spanAt(y)
  if y >= SHOULDER then return X1, X2 end
  local t = clamp((SHOULDER - y) / (SHOULDER - TOP_Y), 0, 1)
  return X1 + (TOP_X1 - X1) * t, X2 + (TOP_X2 - X2) * t
end

local function contains(x, y)
  if y < TOP_Y or y > FLOOR_Y then return false end
  local lo, hi = spanAt(y)
  return x >= lo and x <= hi
end

local function fits(x, y, hw, hh)
  return contains(x - hw, y - hh) and contains(x + hw, y - hh)
    and contains(x - hw, y + hh) and contains(x + hw, y + hh)
end

-- A wall segment is a static box lying wholly outside the boundary, with its
-- inner long face on the segment. This matches the old screen-thick walls but
-- also works for the slanted roof sides.
local function wallBox(ax, ay, bx, by)
  local dx, dy = bx - ax, by - ay
  local len = math.sqrt(dx * dx + dy * dy)
  local nx, ny = dy / len, -dx / len
  local cx, cy = (ax + bx) / 2, (ay + by) / 2
  if (cx - CX) * nx + (cy - CY) * ny < 0 then nx, ny = -nx, -ny end
  return {
    x = cx + nx * WALL.inset,
    y = cy + ny * WALL.inset,
    w = len + WALL.thickness,
    h = WALL.thickness,
    angle = math.atan2(dy, dx),
  }
end

return {
  x1 = X1, x2 = X2,
  topY = TOP_Y, topX1 = TOP_X1, topX2 = TOP_X2,
  shoulderY = SHOULDER, floorY = FLOOR_Y,
  spanAt = spanAt,
  contains = contains,
  fits = fits,
  walls = {
    wallBox(X1, FLOOR_Y, X1, SHOULDER),
    wallBox(X1, SHOULDER, TOP_X1, TOP_Y),
    wallBox(TOP_X1, TOP_Y, TOP_X2, TOP_Y),
    wallBox(TOP_X2, TOP_Y, X2, SHOULDER),
    wallBox(X2, SHOULDER, X2, FLOOR_Y),
  },
}
