# AGENTS.md

LOVE2D 11.5 game template. Immediate-mode rendering; scenes own their drawing and
input. Logical resolution **1280×720** (`W`, `H`), letterboxed into the window;
simulation runs at a fixed **240 Hz**.

## Circus prototype

`src/scene_circus.lua` is the active game. Flow: title → playing → game over
(five rotten eggs). UI text is English because the default font lacks CJK.

- **Stage** — side view; floor at `y=606`, play rect `x=190..1090, y=170..640`.
  `love.physics` at meter 64 and gravity `9.81*64`. Categories: floor=1, actor=2,
  ball=4, prop=8, wall=16. LOVE's `Fixture:setMask(...)` lists categories to
  **exclude**; no args means collide all. Dynamic bodies never sleep, so stacked
  props keep solving contacts when their support moves.
- **Drag** — a MouseJoint pulls the grabbed point toward the cursor with a
  force-limited spring, so the held body follows with real velocity and props
  stacked on it (for example a crate on a plank) are carried by friction. The
  body can swing around the grab; a damping torque proportional to angular
  velocity bleeds off spin while held, with no spring back to the grab-time
  angle. On release, the body keeps its angular velocity and gets the average
  pointer velocity from the last ~80 ms, so flicks throw and a paused release
  drops cleanly. Performers are free-rotating and self-right; canisters unlock
  rotation when grabbed and stay free so their release spin persists; balls stay
  fixed-rotation. Bodies it pushes are capped at 160 px/s and 4 rad/s. Every prop
  keeps its wall collision and every drag target is clamped inside the play area,
  so nothing can be dragged offstage or discarded.
- **Performers** — only `awake` and `dizzy`; dizzy lasts 10 s and is drawn with
  wobble/stars. Scoring or a ball hit makes them dizzy. They cannot be discarded.
  They continuously apply a self-righting torque proportional to their tilt
  (plus damping), so they climb back upright after being thrown or tipped.
  Grabbing one dazes them immediately; after release the drag daze clears on the
  first landing or contact with another prop/performer. Dizzy sources overlap:
  the 10 s spotlight/ball timer and the drag daze are tracked separately, so one
  ending never clears the other.
- **Scoring/eggs** — at spotlight resolution, an awake performer scores (high ×2,
  ball rider ×2, gas ×2; multipliers stack) and becomes dizzy. A dizzy performer
  or a canister inside the circle adds one egg. A knockout alone adds no egg.
- **Spotlight** — 5 s warning, then 0.9 s lit. Normal radius 106, high radius 80
  (high ×2).
- **Balls** — fixed rotation; a released ball keeps its linear throw but has no
  physical spin, while the stripe rolls visually with horizontal speed. A ball
  knocks awake performers dizzy. A performer can mount from the upper 60° cone;
  the rider tracks the ball with gravity 0 and ball contact disabled.
- **Canisters** — click to spray for 5 s (×2 while in gas); once used they are
  permanent clutter and cannot be removed.
- **Stagehands** — appear at either side and offer one prop in a bubble for 30 s;
  the prop gets a body only after it is fully dragged inside (releasing it early
  leaves it in the bubble). The prop pool includes a double-size big crate in
  addition to the normal crate.

## Run / build / test

- Run `love .`; on Windows use `./run.bat` (expects LOVE under `misc/love/` — see
  `misc/love/download.sh`).
- Package: `JS_RUN="node" LOVE_FILE=<persistent-path>/game.love bash misc/build.sh`.
  Use `bash` (the script has no shebang/exec bit); `JS_RUN` defaults to `deno run`,
  so set `node` if deno is unavailable. Add `nomin` to skip minification. Test
  the result with `love <persistent-path>/game.love`.
- `misc/web/build.sh` is project-specific (hard-coded title and local love.js
  checkout); adjust its paths first.
- No unit-test framework; verify with scripted replays (below).

## Layout

| Path | Purpose |
| --- | --- |
| `main.lua` | Boot: sets LOVE require path (`src/?.lua;?.lua`), loads `src/main`. |
| `src/main.lua` | Entry: global font, fade helper, BGM, starts loading scene. |
| `src/base/director.lua` | Window/scale, fixed-step loop, input routing, scene switching, replay harness. |
| `src/scene_loading.lua` | Boot scene; loads images one per tick, then runs its callback. |
| `src/scene_circus.lua` | Active circus prototype (rules above). |
| `src/scene_test.lua` | Example scene — copy this for new scenes. |
| `src/utils/draw.lua` | Asset discovery/loading, `img`/`shadow`/`enclose`. |
| `src/utils/audio.lua` | SFX registry and gapless BGM loop. |
| `src/utils/button.lua` | Immediate-mode button. |
| `img/`, `aud/` | Assets, scanned recursively at startup. |

## Runtime model

`src/main.lua` creates the loading scene with `director.set_scene(...)`. When
images finish, its callback replaces it with `scene_circus` (the fade is
currently disabled by `not true`).

Director API:

- `director.set_scene(s)` — boot only, no transition.
- `director.replace_scene(new, transition)` — swap scenes; both scenes update
  until the transition ends, then the old scene's `destroy()` runs.
- `director.add_update(fn)` — global hook called each fixed step (receives the
  frame's `dt`).

Transitions are `{ dur = ticks, draw = function(x, lastScene, curScene) end }`.
Built-in: `_G.transition_fade(r, g, b, dur)`, `dur` in ticks (default 120 = 0.5 s).

The loop runs up to 16 steps of `1/240` per frame. Each step calls
`lastScene:update()` (if any), `curScene:update()`, then every `add_update` hook.
`REPLAY_SPEED` raises the per-frame step cap for fast scripted replays.

Drawing is scaled/translated into the 1280×720 space; `love.graphics.clear` is
wrapped to clip to the game area. Don't alter the transform or scissor outside a
temporary `push`/`pop`.

Input arrives in logical coordinates:

- Left mouse only. `press → move (while held) → release`; `hover` fires on every
  pointer move. All four callbacks are required.
- During a transition, `press` is ignored; a release goes only to the scene that
  was pressed.
- `shift` toggles fullscreen on desktop; `ctrl`/`cmd + q` quits. Other keys go to
  optional `scene.keypress` / `scene.keyrel`.

## Scene contract

A scene is a table returned by a factory. Required: `press(x,y)`, `hover(x,y)`,
`move(x,y)`, `release(x,y)`, `update()`, `draw()`. Optional: `keypress(key)`,
`keyrel(key)`, `destroy()`.

```lua
-- src/scene_foo.lua
local draw = require 'utils/draw'

return function ()
  local s = {}
  local W, H = W, H
  local title = love.graphics.newText(_G['global_font'](80), 'Hello')

  s.press = function (x, y) end
  s.hover = function (x, y) end
  s.move = function (x, y) end
  s.release = function (x, y) end

  s.update = function () end
  s.draw = function ()
    love.graphics.clear(0.99, 0.98, 0.88)
    draw.img('intro_bg', W / 2, H / 2, W, H)
    draw.shadow(0.1, 0.1, 0.1, 1, title, W / 2, H * 0.35)
  end
  s.destroy = function () end

  return s
end
```

Swap it in with `director.replace_scene(require('scene_foo')(),
_G['transition_fade'](0.1, 0.1, 0.1))`. To re-enter the same module, `require`
it lazily inside the callback (as `scene_test` does).

## Drawing & images

`draw` is callable; helpers:

- `draw(drawable, x, y, w, h, ax, ay, r)` — centered by default; `w` alone keeps
  the aspect ratio.
- `draw.img(name, ...)`, `draw.shadow(r,g,b,a, drawable, ...)`, and
  `draw.enclose(drawable, w, h)` (rounded outline with `getDimensions`/`draw`,
  for buttons). Also `draw.get/load/unload(name)`.
- Helpers don't set color; call `love.graphics.setColor(...)` first.

Images under `img/**` (`.png`/`.jpg`) are discovered at startup. A name is the
path below `img/` minus extension, with `/` separators (`img/ui/start.png` →
`'ui/start'`). No registration is needed; restart after adding files. All images
load up-front in `scene_loading` (one per tick via `draw.load_img_step`), so
scenes can assume they exist.

Fonts: `_G['global_font'](size)` returns a cached default font (28 and 36 are
preloaded).

## Audio

Non-`bg_*` `.ogg` files under `aud/**` register as `sources[name]` (path below
`aud/`, no extension); `bg_` files are for streamed music.

- `audio.sfx(name, delay, loop)`, plus `sfx_stop`, `sfx_vol`, `sfx_cancel_all`.
  Scheduled delays advance through `audio.sfx_update(dt)` (driven from
  `add_update`).
- `audio.loop(introPath, introLen, loopPath, loopLen, bufSize)` returns
  `source, update`; call `update()` regularly to refill buffers. Lengths are in
  seconds, and intro/loop formats must match. BGM setup lives in `src/main.lua`.

## Buttons

`button(drawable, onClick)` returns a table with `x`, `y` (center), `s` (extra
scale), `enabled`, and `press`/`move`/`release`/`update`/`draw`. `drawable` is an
Image, Text, or `draw.enclose(...)` wrapper. Hover scales to 1.12×; a click fires
only if released inside. Feed it pointer events; it returns `true` when consumed.
Set the color before drawing.

## Replay testing

The director runs scripts via `REPLAY_SCRIPT`, writing screenshots to
`REPLAY_DIR` (choose writable, persistent paths):

```
1.0 screenshot loading.png
2.0 screenshot initial.png
2.1 move 640 468
2.2 press 640 468
2.4 release 640 468
2.6 keydown n
3.2 screenshot next.png
```

```
REPLAY_SCRIPT=<path>/replay.txt REPLAY_DIR=<path>/out love .
REPLAY_SPEED=4 REPLAY_SEED=25 REPLAY_SCRIPT=... REPLAY_DIR=... love .
```

- Lines are `<seconds> <action> [args]`. Actions: `move X Y`, `press X Y`,
  `release X Y`, `keydown KEY`, `keyup KEY`, `screenshot NAME.png`.
- `REPLAY_SPEED` fast-forwards the replay clock and fixed steps (normal play
  remains 240 Hz). `REPLAY_SEED` makes random choices reproducible and overrides
  the boot seed. Large speeds reduce screenshot timing precision.
- Coordinates are logical 1280×720; keys use LOVE names. Keep lines chronological.
- Screenshots use window resolution; a display is required (`xvfb-run` if
  headless). Real input is disabled while replaying.
- The process quits ~0.2 s after the last event and pending screenshots.
- Assets load first, so leave a generous first timestamp (`*finish` marks
  completion). The template's Start button is around `(640, 468)`.

## Gotchas

- `scene.update()` gets **no `dt`** and runs 240 times per second.
- All `love.*` callbacks live in `director.lua`; add logic via scene hooks or
  `add_update`, not by overriding them. Root `main.lua` is the LOVE entry point.
- `W`, `H`, `_G['global_font']`, `_G['transition_fade']` are intentional globals;
  prefer locals elsewhere.
- Missing image/audio names fail when used, not at registration; check `img/` and
  `aud/` when a name looks wrong.
