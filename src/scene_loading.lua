local director = require 'base/director'
local draw = require 'utils/draw'

return function (complete_fn)
  local s = {}
  local W, H = W, H

  local T = 0
  local progress, total
  local prio_done = false

  local butterfly_x = W * 0.05
  local butterfly_y = H * 0.9

  s.press = function (x, y)
  end

  s.hover = function (x, y)
  end

  s.move = function (x, y)
  end

  s.release = function (x, y)
  end

  s.update = function ()
    T = T + 1
    if total == nil or progress < total then
      local name
      progress, total, prio_done, name = draw.load_img_step()
      print(string.format('%d/%d %s', progress, total, name))
      if progress == total then
        print('*finish')  -- This removes the progress text in the web page
        complete_fn()
      end
    end
    local target_x = W * (0.05 + 0.85 * (progress / total))
    local target_y = H * (0.9 + 0.01 * math.sin(T / 240 * math.pi))
    butterfly_x = butterfly_x + (target_x - butterfly_x) * 0.025
    butterfly_y = butterfly_y + (target_y - butterfly_y) * 0.025
  end

  s.draw = function ()
    love.graphics.clear(0, 0, 0)
    if prio_done then
      local frame = 1 + math.floor(T / 240 * 24) % 16
      draw.img('props/performer-1-dizzy',
        W * 0.95, H * 0.9, 92 / 1.5, nil)
      draw.img(string.format('props/ball', frame),
        butterfly_x, butterfly_y, 171 / 1.5, nil, nil, nil, --[[ r ]] butterfly_x / 80)
    end
  end

  s.destroy = function ()
  end

  return s
end

