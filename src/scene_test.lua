local director = require 'base/director'
local draw = require 'utils/draw'
local audio = require 'utils/audio'
local button = require 'utils/button'

return function (n)
  local s = {}
  local W, H = W, H
  local font = _G['global_font']

  n = n or 1
  local t1 = love.graphics.newText(font(80), 'Scene ' .. n)

  local btn = button(
    draw.enclose(love.graphics.newText(font(36), 'Start'), 120, 60),
    function ()
      director.replace_scene(require('scene_test')(n + 1), _G['transition_fade'](0.1, 0.1, 0.1))
      audio.sfx('newspaper')
    end
  )
  btn.x = W * 0.5
  btn.y = H * 0.65
  local buttons = { btn }

  s.press = function (x, y)
    for i = 1, #buttons do if buttons[i].press(x, y) then return true end end
  end

  s.hover = function (x, y)
  end

  s.move = function (x, y)
    for i = 1, #buttons do if buttons[i].move(x, y) then return true end end
  end

  s.release = function (x, y)
    for i = 1, #buttons do if buttons[i].release(x, y) then return true end end
  end

  s.keypress = function (key)
  print(key)
    if key == 'n' then
      n = n + 10
      t1 = love.graphics.newText(font(80), 'Scene ' .. n)
    end
  end

  local T = 0

  s.update = function ()
    for i = 1, #buttons do buttons[i].update() end
    T = T + 1
  end

  s.draw = function ()
    love.graphics.clear(0.996, 0.988, 0.878)
    love.graphics.setColor(1, 1, 1)
    draw.img('intro_bg', W / 2, H / 2, W, H)
    draw.shadow(0.1, 0.1, 0.1, 1, t1, W / 2, H * 0.35)

    love.graphics.setColor(0.1, 0.1, 0.1)
    for i = 1, #buttons do buttons[i].draw() end

    love.graphics.setColor(1, 1, 1)
    draw.img('blossom',
      W * (0.8 + math.sin(T / 100) * 0.1),
      H * (0.8 + math.cos(T / 100) * 0.2))
  end

  s.destroy = function ()
  end

  return s
end
