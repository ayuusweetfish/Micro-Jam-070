local director = require 'base/director'

if os.getenv('REPLAY_SEED') == nil then love.math.setRandomSeed(0) end

------------ Font ------------

local fontSizeFactory = function (path, preload)
  local font = {}
  if preload ~= nil then
    for i = 1, #preload do
      local size = preload[i]
      if path == nil then
        font[size] = love.graphics.newFont(size)
      else
        font[size] = love.graphics.newFont(path, size)
      end
    end
  end
  return function (size)
    if font[size] == nil then
      if path == nil then
        font[size] = love.graphics.newFont(size)
      else
        font[size] = love.graphics.newFont(path, size)
      end
    end
    return font[size]
  end
end
_G['global_font'] = fontSizeFactory(nil, {28, 36})
love.graphics.setFont(_G['global_font'](40))

------------ Transition ------------

_G['transition_fade'] = function (r, g, b, dur)
  return {
    dur = dur or 120,
    draw = function (x, lastScene, curScene)
      local opacity = 0
      local easeCubic = function (x)
        if x < 0.5 then return x ^ 3 * 4
        else return 1 - (1 - x) ^ 3 * 4 end
      end
      if x < 0.5 then
        lastScene:draw()
        opacity = easeCubic(x * 2)
      else
        curScene:draw()
        opacity = easeCubic(2 - x * 2)
      end
      local wDev, hDev = love.graphics.getDimensions()
      love.graphics.push()
      love.graphics.origin()
      love.graphics.setScissor()
      love.graphics.setColor(r, g, b, opacity)
      love.graphics.rectangle('fill', 0, 0, wDev, hDev)
      love.graphics.pop()
    end
  }
end

------------ Audio ------------

local audio = require 'utils/audio'
local bgm, bgm_update

------------ Image sampling ------------

-- Pick the texture sampling before the loading scene creates the images.
-- See circus_config.render for the opt-in smooth (mipmapped) sampling.
require('utils/draw').set_smooth_sampling(
  require('circus_config').render.smoothSampling)

director.set_scene(require('scene_loading')(function ()
  bgm, bgm_update = audio.loop(
    nil, 0,
    'aud/bg_饭_0523a.ogg', (36 * 3) / (184.5 / 60),
    1600 * 4)
  bgm:setVolume(0)

  director.replace_scene(
    require('scene_circus')(),
    not true and _G['transition_fade'](0.1, 0.1, 0.1) or nil)
end, true))

local sinceAudioUpdate = 0

director.add_update(function (dt)
  sinceAudioUpdate = sinceAudioUpdate + dt
  if sinceAudioUpdate >= 0.5 then
    sinceAudioUpdate = sinceAudioUpdate - 0.5
    if bgm_update then bgm_update() end
  end
  audio.sfx_update(dt)
end)
