W = 1280
H = 720

local isMobile = (love.system.getOS() == 'Android' or love.system.getOS() == 'iOS')
local isWeb = (love.system.getOS() == 'Web')

love.window.setMode(
  W,
  H,
  { fullscreen = false, highdpi = true, resizable = isWeb }
)

local globalScale, Wx, Hx, offsX, offsY

local updateLogicalDimensions = function ()
  love.window.setTitle('What a Circus!')
  local wDev, hDev = love.graphics.getDimensions()
  globalScale = math.min(wDev / W, hDev / H)
  Wx = wDev / globalScale
  Hx = hDev / globalScale
  offsX = (Wx - W) / 2
  offsY = (Hx - H) / 2
end
updateLogicalDimensions()

function love.resize()
  updateLogicalDimensions()
end

local curScene = nil
local lastScene = nil
local transitionTimer = 0
local currentTransition = nil

local set_scene = function (s)
  curScene = s
end

local replace_scene = function (newScene, transition)
  lastScene = curScene
  curScene = newScene
  transitionTimer = 0
  currentTransition = transition or {
    dur = 0,
    draw = function (x, lastScene, curScene) end,
  }
end

local pointerScene = nil
-- The pointer is drawn in place of the system cursor. Touchscreens have no
-- hover, so on them show it only while a finger is down. Stay hidden until the
-- first input so a touchscreen browser does not show a stray hand at startup.
local pointerTouch = isMobile
local pointerDown = false
local pointerSeen = false
local lastTouch = -math.huge
local note_pointer = function (istouch)
  pointerSeen = true
  if istouch == true then
    pointerTouch = true
  elseif not pointerDown
    and love.timer.getTime() - lastTouch > 0.25 then
    -- Switching to mouse mode while a finger is down would make the release
    -- leave the cursor visible, so wait for the touch events to finish.
    pointerTouch = isMobile
  end
end
local touchCount = 0
local note_touch = function ()
  pointerSeen = true
  pointerTouch = true
  lastTouch = love.timer.getTime()
end
local pointer_press = function (x, y, button, istouch)
  if button ~= 1 then return end
  note_pointer(istouch)
  if lastScene ~= nil then return end
  pointerScene = curScene
  pointerDown = true
  curScene.press(x, y)
end
local pointer_move = function (x, y, button, istouch)
  note_pointer(istouch)
  curScene.hover(x, y)
  if pointerScene ~= curScene then return end
  curScene.move(x, y)
end
local pointer_release = function (x, y, button, istouch)
  if button ~= 1 then return end
  note_pointer(istouch)
  pointerDown = false
  if pointerScene ~= curScene then return end
  curScene.release(x, y)
  pointerScene = nil
end

local isLCmdDown, isRCmdDown = false, false
local keyLCmd, keyRCmd =
  unpack(love.system.getOS() == 'OS X' and {'lgui', 'rgui'} or {'lctrl', 'rctrl'})
local keypress = function (key)
  if key == 'lshift' then
    if not isMobile and not isWeb then
      love.window.setFullscreen(not love.window.getFullscreen())
      updateLogicalDimensions()
    end
  elseif key == keyLCmd then isLCmdDown = true
  elseif key == keyRCmd then isRCmdDown = true
  elseif key == 'q' and (isLCmdDown or isRCmdDown) then
    love.event.quit()
  elseif curScene.keypress ~= nil then
    curScene.keypress(key)
  end
end
local keyrel = function (key)
  if key == keyLCmd then isLCmdDown = false
  elseif key == keyRCmd then isRCmdDown = false
  elseif curScene.keyrel ~= nil then
    curScene.keyrel(key)
  end
end

function love.mousepressed(x, y, button, istouch, presses)
  pointer_press(x / globalScale - offsX, y / globalScale - offsY, button, istouch)
end
function love.mousemoved(x, y, button, istouch)
  pointer_move(x / globalScale - offsX, y / globalScale - offsY, button, istouch)
end
function love.mousereleased(x, y, button, istouch, presses)
  pointer_release(x / globalScale - offsX, y / globalScale - offsY, button, istouch)
end
-- Web builds can report synthesized mouse events with a missing istouch flag.
-- The touch callbacks are reliable, so also derive the pointer state from them.
function love.touchpressed(id, x, y)
  note_touch()
  touchCount = touchCount + 1
  pointerDown = true
end
function love.touchmoved(id, x, y)
  note_touch()
  pointerDown = true
end
function love.touchreleased(id, x, y)
  note_touch()
  touchCount = math.max(0, touchCount - 1)
  pointerDown = touchCount > 0
end
function love.keypressed(key)
  keypress(key)
end
function love.keyreleased(key)
  keyrel(key)
end

local T = 0
local timeStep = 1 / 240
local extraUpdateFns = {}
local max_steps = 16

local function step_once(hook_dt)
  if lastScene ~= nil then
    lastScene:update()
    transitionTimer = transitionTimer + 1
  end
  curScene:update()
  for i = 1, #extraUpdateFns do extraUpdateFns[i](hook_dt) end
end

function love.update(dt)
  T = T + dt
  local count = 0
  while T > timeStep and count < max_steps do
    T = T - timeStep
    count = count + 1
    step_once(dt)
  end
end

local add_update = function (fn)
  extraUpdateFns[#extraUpdateFns + 1] = fn
end

local orig_clear = love.graphics.clear
love.graphics.clear = function (r, g, b)
  love.graphics.setScissor()
  orig_clear(r, g, b)
  love.graphics.setScissor(
    offsX * globalScale, offsY * globalScale,
    W * globalScale, H * globalScale)
end

function love.draw()
  love.graphics.push()
  love.graphics.setColor(1, 1, 1)
  love.graphics.setScissor()
  love.graphics.scale(globalScale)
  love.graphics.translate(offsX, offsY)
  if lastScene ~= nil then
    local x = transitionTimer / currentTransition.dur
    currentTransition.draw(x, lastScene, curScene)
    if x >= 1 then
      if lastScene.destroy then lastScene.destroy() end
      lastScene = nil
    end
  else
    curScene.draw()
  end
  love.graphics.pop()
end

-- Scripted replay, activated by REPLAY_SCRIPT. Screenshots go to REPLAY_DIR.
-- The replay drives the fixed simulation directly, so script timing does not
-- depend on the render frame rate. Screenshot events stop the run for one
-- draw/present so the capture matches that exact simulation state.
-- Lines: <seconds> <action> [args]
--   move <x> <y> | press <x> <y> | release <x> <y>
--   keydown <key> | keyup <key>
--   screenshot <name.png>
-- Coordinates are in game space (WxH).
local replay_script = os.getenv('REPLAY_SCRIPT')
if replay_script ~= nil then
  local out_dir = os.getenv('REPLAY_DIR') or '/tmp/replay'
  os.execute('mkdir -p ' .. string.format('%q', out_dir))

  local events = {}
  for line in io.lines(replay_script) do
    local time, action, a, b =
      line:match('^%s*(%S+)%s+(%S+)%s*(%S*)%s*(%S*)')
    time = time and tonumber(time)
    if time and action then
      events[#events + 1] = { time = time, action = action, a = a, b = b }
    end
  end

  -- REPLAY_SEED makes the scene's random choices reproducible.
  local seed = tonumber(os.getenv('REPLAY_SEED') or '')
  if seed then love.math.setRandomSeed(seed) end

  local index = 1
  local pending = 0
  local sim_time = 0
  local EPS = 1e-6

  -- Transitions normally finish in love.draw. Replay may take many simulation
  -- steps between draws, so finish them before dispatching the next event.
  local function finish_transition()
    if lastScene ~= nil and transitionTimer >= currentTransition.dur then
      if lastScene.destroy then lastScene.destroy() end
      lastScene = nil
    end
  end

  local function capture(name)
    pending = pending + 1
    love.graphics.captureScreenshot(function (image)
      local path = out_dir .. '/' .. name
      local file, err = io.open(path, 'wb')
      if file then
        file:write(image:encode('png'):getString())
        file:close()
      else
        print('replay: cannot write ' .. path .. ': ' .. tostring(err))
      end
      pending = pending - 1
    end)
  end

  local function dispatch(ev)
    local action = ev.action
    if action == 'move' then
      pointer_move(tonumber(ev.a), tonumber(ev.b))
    elseif action == 'press' then
      pointer_press(tonumber(ev.a), tonumber(ev.b), 1)
    elseif action == 'release' then
      pointer_release(tonumber(ev.a), tonumber(ev.b), 1)
    elseif action == 'keydown' then
      keypress(ev.a)
    elseif action == 'keyup' then
      keyrel(ev.a)
    elseif action == 'screenshot' then
      capture(ev.a)
    else
      print('replay: unknown action ' .. action)
    end
  end

  -- Ignore real input while the script is running.
  love.mousepressed = function () end
  love.mousemoved = function () end
  love.mousereleased = function () end
  love.keypressed = function () end
  love.keyreleased = function () end

  love.update = function ()
    while index <= #events do
      local ev = events[index]
      while sim_time < ev.time - EPS do
        step_once(timeStep)
        sim_time = sim_time + timeStep
      end
      finish_transition()
      dispatch(ev)
      index = index + 1
      -- Let this frame draw and capture before advancing further.
      if ev.action == 'screenshot' then return end
    end
    if pending == 0 then love.event.quit() end
  end
end

return {
  set_scene = set_scene,
  replace_scene = replace_scene,
  add_update = add_update,
  cursor_visible = function ()
    return pointerSeen and (not pointerTouch or pointerDown)
  end,
}
