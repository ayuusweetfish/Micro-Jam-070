local imgs = {}

local img_paths = {}
local img_data = {}

-- Mipmaps let the large hand-drawn art sample smoothly when it is scaled
-- down; without them the ink lines alias and read as pixel-art steps.
-- The feature requires full non-power-of-two support, so keep the plain
-- bilinear fallback where the renderer cannot provide it.
local full_npot = love.graphics.getSupported()['fullnpot']

-- Opt-in smooth art sampling: off by default so the very small props keep
-- their ink contrast. Turn it on before images are loaded (see
-- circus_config.render.smoothSampling).
local smooth_sampling = false
local set_smooth_sampling = function (enabled)
  smooth_sampling = enabled == true
end

local imgs_to_load = {}
local function find_imgs(path)
  local files = love.filesystem.getDirectoryItems('img' .. path)
  for i = 1, #files do
    local basename = files[i]
    if basename:sub(-4) == '.png' or basename:sub(-4) == '.jpg' then
      local name = (path .. '/' .. basename:sub(1, #basename - 4)):sub(2)
      local img_path = 'img' .. path .. '/' .. basename
      img_paths[name] = img_path
      imgs_to_load[#imgs_to_load + 1] = name
    else
      if love.filesystem.getInfo('img' .. path .. '/' .. basename).type == 'directory' then
        find_imgs(path .. '/' .. basename)
      end
    end
  end
end
find_imgs('')
local is_priority_load = function (name)
  return name == 'props/ball' or name == 'props/performer-1-dizzy'
end
table.sort(imgs_to_load, function (a, b)
  local a_priority = (is_priority_load(a) and 0 or 1)
  local b_priority = (is_priority_load(b) and 0 or 1)
  if a_priority ~= b_priority then return a_priority < b_priority end
  return a < b
end)
local n_prio_imgs = 0
for i = 1, #imgs_to_load do
  if not is_priority_load(imgs_to_load[i]) then break end
  n_prio_imgs = i
end

local load_single_image = function (name)
  local use_mipmaps = smooth_sampling and full_npot
  local i = love.graphics.newImage(img_data[name], { mipmaps = use_mipmaps })
  -- Bilinear magnification + trilinear minification when smooth sampling is
  -- on: the smooth look the brush-style artwork wants at every on-screen size.
  i:setFilter('linear', 'linear', 1)
  if use_mipmaps then i:setMipmapFilter('linear') end
  imgs[name] = i
  return i
end

local unload_single_image = function (name)
  imgs[name]:release()
  imgs[name] = nil
end

local imgs_to_load_ptr = 0
-- Returns (progress, total, prio_done, name)
local load_img_step = function ()
  if imgs_to_load_ptr >= #imgs_to_load then return end
  imgs_to_load_ptr = imgs_to_load_ptr + 1
  local name = imgs_to_load[imgs_to_load_ptr]
  local data = love.image.newImageData(img_paths[name])
  img_data[name] = data
  -- XXX: May as well skip if images are large
  load_single_image(name)
  return imgs_to_load_ptr, #imgs_to_load, imgs_to_load_ptr >= n_prio_imgs, name
end


local draw = function (drawable, x, y, w, h, ax, ay, r)
  ax = ax or 0.5
  ay = ay or 0.5
  r = r or 0
  local iw, ih = drawable:getDimensions()
  local sx = w and w / iw or 1
  local sy = h and h / ih or sx
  love.graphics.draw(drawable,
    x, y, r,
    sx, sy,
    ax * iw, ay * ih)
end

local img = function (name, x, y, w, h, ax, ay, r)
  draw(imgs[name], x, y, w, h, ax, ay, r)
end

local shadow = function (R, G, B, A, drawable, x, y, w, h, ax, ay, r)
  love.graphics.setColor(R / 2, G / 2, B / 2, A * A / 2)
  draw(drawable, x + 1, y + 1, w, h, ax, ay, r)
  love.graphics.setColor(R, G, B, A)
  draw(drawable, x - 1, y - 1, w, h, ax, ay, r)
end

local enclose = function (drawable, w, h, extraOffsX, extraOffsY)
  local iw, ih = drawable:getDimensions()
  local offsX = (w - iw) / 2 + (extraOffsX or 0)
  local offsY = (h - ih) / 2 + (extraOffsY or 3)  -- Font specific
  local s = {}
  s.getDimensions = function (self)
    return w, h
  end
  s.draw = function (self, x, y, sc)
    love.graphics.rectangle('line', x, y, w * sc, h * sc, 10)
    love.graphics.draw(drawable, x + offsX * sc, y + offsY * sc, 0, sc)
  end
  return s
end

local draw_ = {
  load_img_step = load_img_step,
  load = load_single_image,
  unload = unload_single_image,
  set_smooth_sampling = set_smooth_sampling,

  get = function (name) return imgs[name] end,
  -- The ImageData every image was loaded from, kept for silhouette queries
  -- and other pixel-level inspection.
  data = function (name) return img_data[name] end,
  img = img,
  shadow = shadow,
  enclose = enclose,
}
setmetatable(draw_, { __call = function (self, ...) draw(...) end })
return draw_
