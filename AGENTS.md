# AGENTS.md

LOVE2D 11.5 game template. Immediate-mode rendering; scenes own their drawing and
input. Logical resolution **1280×720** (`W`, `H`), letterboxed into the window;
simulation runs at a fixed **240 Hz**.

## Working agreement

- Least code that works: short functions, few abstractions, no speculative options.
  Comments explain *why* (invariants, magic numbers), not *what*. Don't reformat or
  re-comment code you didn't otherwise change.
- Small, self-contained steps: one logical change, `love .` still runs, then commit.
  Keep fixes to that change in that commit; no drive-by edits.
- Commit messages: imperative, sentence case (see `git log`).
- Amend only the tip commit, only while it is unpushed, only to fix that same change.
  Don't push unless asked.
- Author and committer name your model, not the machine user. Leave `git config`
  alone; set both per commit:
  `git -c user.name='<Model-Name>' -c user.email='<model-name>@<user>.localhost' commit -m '…'`
  Use your own model name for `<Model-Name>` and `<model-name>`, and your local
  Git user, lower-cased, for `<user>` (`git config user.name`); never copy another
  machine's. Pass the same flags to `--amend`, which re-reads the committer.

## Circus prototype

`src/scene_circus.lua` is the active game. Flow: bright title → playing on a
dark stage → game over (five rotten eggs). UI text is English because the
default font lacks CJK.

- **Tutorial** — on by default, the first show is a guided empty stage. The
  stagehand enters after a one-second beat; drag the lone performer in from the
  bubble, then release them in the low spotlight. Impacts never make a performer
  dizzy during it. Restarts in the same session skip it.
- **Stage** — Box2D uses the config's `physics.meter` (64 px) and
  `physics.gravity` (`9.81*64`). The lower stage is the authored rectangle
  (`x=190..1090`, floor `y=606`, side walls up to `y=170`), and above that the
  collision follows the tent roof: `circus_bounds` scans the backdrop once and
  builds a trapezoidal cap (about `x=256..1029` at `y=39`, widening to the
  walls at the shoulder). All admitted objects stay inside this shape, and
  spotlights may be placed anywhere inside it. Dynamic bodies stay awake so
  props respond when their support moves.
  The opening stage holds the one fixed performer plus one to three random
  props from the config's weights; each prop is set down on the floor or
  stacked on a prop at least as wide as itself. Seesaws always stand alone on
  the floor.
- **Scale** — every physical kind has one `scale` entry in the config. It
  multiplies the drawing, collider shapes, compound parts and joint offsets
  together; density is unchanged, so body mass follows the collider area
  (scale squared). It applies on stage, in stagehand bubbles and in wish icons.
  Actors default to 1.30; the strongman is another 30% larger (`1.30 * 1.30`).
  His standing body is fitted to the drawn silhouette (16 horizontal bands),
  so props collide with the visible edge instead of the low body circle.
- **Drag** — a force-limited MouseJoint pulls at the original grab point. Held
  props keep their collisions and retain their physical velocity on release.
  Angular damping reduces spin on held rectangular props. Held performers keep
  a fixed physical rotation while dragged, use a small visual lean, and
  self-right after release.
- **Pointer** — the tutorial hand is the in-game cursor: pinched while a drag
  is active and open when the mouse is up.
- **Pause** — a round pause button at the top right freezes the show. The
  frozen frame dissolves to black and white through a fine particle mask
  (`circus_pause.lua`); the foreground shows the session time and score, a
  dizzy-performer tile with a question mark that opens a three-page placeholder
  manual (rectangles stand in for art and text, arrow buttons page it, clicking
  outside returns to pause), and a continue button. Continuing plays the same
  mask backwards while the simulation stays frozen. The scene's clock freezes
  while the overlay is open, so the pause time is not counted.
- **Props** — the bench uses the stool art with a seat-and-two-legs compound
  collider. The A-frame ladder collides as two angled leg bars plus a top
  platform and can be dragged anywhere by its outline; a performer dropped near
  its top perches there and counts as riding. The seesaw uses `seesaw-base` as
  a heavy compound stand that can rotate freely, and `seesaw-plank` as a hinged
  board balanced on the bolt. Only the base is grabbable (its whole outline
  works as a handle, including the arch), so dragging it moves the whole
  seesaw; the hinge is limited to ±30° and a performer on either end tips the
  board.
- **Trumpet** — one can start on the opening stage (the opening props are
  random), and stagehands occasionally bring one. A free performer who touches
  it automatically picks it up and plays. Tired or dizzy performers cannot take it.
  A dizzy performer drops it at once; after scoring, the instrument stays
  through the perform animation and drops when the tired pose takes over.
  Dragging a performer who already holds it keeps the trumpet. A
  trumpet-playing performer can satisfy a wish's trumpet component. While
  merely carrying it, a performer keeps the normal pose with the small trumpet
  drawn over it; the combined ready-to-play drawing appears only during the
  perform animation (drawn at 0.8× the standing actor's size for the regular
  performer, full size for the strongman).
- **Performers** — scoring causes fatigue equal to 2.4× the current spotlight
  spawn interval (so fatigue shortens as the show speeds up; this is twice the
  old 1.2×, so every actor stays tired twice as long). The strongman
  performs twice before tiring, and his fatigue then lasts twice as long. A
  closing speed of at least 720 px/s along the normal at a collision point
  causes 8 s of dizziness. Picking up a performer also makes them dizzy until
  they are released and touch the floor or another object. Fatigue and timed
  dizziness recover independently of this. The TIRED label is currently blue.
  Once the perform animation ends, a tired performer cannot ride or be ridden:
  fatigue breaks any stack it is part of, and its collider switches from the
  standing body to a silhouette fitted to the collapsed tired drawing (the
  strongman's standing body is already fitted to his drawing; tired-1 and
  tired-2 get separate colliders; the strongman's tied art is shared by his
  tired and dizzy poses). The sprite follows the body's physics rotation, and
  performers keep self-righting while tired. Each of the four outfits has a
  complete sprite set
  (`props/performer-N-*`, plus the matching `props/trumpet-performer-N`);
  drawing selects the set by `outfitIndex` and does not tint it. The strongman
  is a performer with a wider, heavier body (base r=35 instead of 24, scaled
  another 30% beyond the actor default, with a silhouette-fitted standing
  collider) and his own art set
  (`props/strongman-*` plus `props/trumpet-strongman`): standing,
  dragged, performing, tired/dizzy, and playing the trumpet. He has no outfit
  color, so he never satisfies a color wish by himself, but he counts for every
  other performer wish. He is too heavy to knock dizzy: impacts, topples and
  being set down leave him standing (`immuneToDizzy` in the config), though
  fatigue after performing still applies. Riders on a strongman sit on the top
  of his drawing instead of inside his collider: a rider dropped over his back
  sticks to the top and snaps there like a ball mount. He no longer starts on
  the opening stage; stagehands offer him now and then, at half the usual
  prop rate.
- **Scoring and eggs** — at spotlight resolution, a ready performer scores
  when released. High spots, riding, and playing the trumpet each multiply the
  score by two. A tired or dizzy performer in the light adds one egg and
  panics: if the player is dragging them, the grab drops immediately and they
  fall straight down, while the sprite buzzes at fly-wing frequency and turns
  into a pure black-and-white silhouette until that egg splats on the wall.
  Eggs normally fly in from the audience in a parabola; an egg released by an
  unmet wish instead leaves its thought bubble and arcs up to the wall. Either
  way it lands as one of three splats on the tent wall; the stain dries dark
  over a second and spotlights do not light it again. The result screen waits
  one second after the fifth egg splats.
- **Spotlight** — 8 s warning, 0.9 s lit, then a 0.4 s fade. Each spotlight
  keeps that countdown. Spawns average 9.3 s apart and the spawn frequency
  doubles over 120 s, so multiple spotlights are warning at once later in the
  show; every gap is jittered around the ramped interval (0.62–1.38×) so the
  rhythm is irregular. Sometimes the next spot re-hits roughly where the
  previous one was, but only after that earlier spot's judging saw a performer
  succeed (a live previous spot is ignored for the spacing rule).
  Live spot centers normally stay at least a quarter of the stage width apart,
  but a spot only needs its center inside the fitted tent shape, so a pool
  may hang over walls and the floor. The light centre cannot be higher than a
  stack of a third of the objects currently on stage would stand, counting
  every prop, performer and the strongman at its drawn height. Normal radius
  is 106 and high radius is 80. A big spot with twice the radius (and so twice
  the circumference) can appear only while at least five performers are on
  stage; its judging circle, light pool, hint sweep and blur all scale with
  the pool. The show stays on the dark backdrop; warning hints are
  damped Lissajous sweeps, one per pale pool: a pool starts small and far out,
  hunts around the spot with a contracting harmonic path, and settles into the
  spot's center and radius by the end of the warning, with the contraction
  clearing slow-then-fast. The hint pools start heavily gaussian-blurred (they read as
  soft smudges, not circles) and sharpen to zero blur when the light enters
  the judging state; the blur clears with the same slow-then-fast curve. A lit
  spot reveals the bright art at full opacity and has no outline.
- **Audience wishes** — the first wish arrives 15 s after the show starts and
  the interval shrinks to 10 s over 120 s. Wishes appear in one of five
  thought-bubble slots on the apron below the stage. The weighted pool is a
  specific outfit color (0.5), a performer on a ball (0.5), a performer at
  big-crate height (0.5), a performer at double big-crate height (0.1), two
  performers at once (0.5), a two-performer stack (0.25), or a three-performer
  stack (0.1). Every non-color wish has a 25% chance to also require a specific
  outfit color, and every wish has a 1/8 chance to also require playing the
  trumpet. Wish actors show the outfit artwork directly: uncolored wishes use
  the default outfit, a color wish uses the requested outfit, and supporting
  actors in a composite wish use other outfits. A small trumpet badge marks
  the composable trumpet requirement. A wish pops when a spotlight score
  satisfies it. Generation rejects any wish that would imply (or be implied by)
  an active wish, so no waiting pair is redundant. If five are waiting, the
  next wish turns the oldest bubble into a rotten egg: its icon shrinks as the
  egg grows for one second, then the egg flies out of the bubble, and the slot
  refills two seconds after the launch.
- **Balancing** — balls roll and bounce. A performer can stand on a ball,
  another performer, or the ladder's top platform; once a performer's perform
  animation ends, being tired stops them riding or being ridden. A ball or
  performer support is braked toward the surface below it and gets a small
  sway. A horizontal speed above 200 px/s topples the rider and causes
  dizziness. A rider on the strongman snaps to the top of his drawing rather
  than his collision circle, and a rider released over his back sticks there.
  A newly mounted rider settles briefly before the balance speed limit
  applies, and after leaving a support there is a short mount cooldown, so a
  heavy rider and a light support cannot pump energy by repeatedly mounting
  and breaking apart.
- **Stagehands** — the first arrives after about 4 s and later arrivals average
  one every 20 s. They offer props in bubbles for 30 s, including a big crate,
  a bench, a trumpet, and (less often) the strongman. A prop becomes
  collidable as soon as its full shape fits on stage without overlapping
  another body. Releasing a preview early returns it to the stagehand. A
  performer keeps the outfit index shown in the bubble.

## Run / build / test

- Run `love .`; on Windows run `.\misc\love\love-11.5-win64\love.exe .` (it
  expects LOVE under `misc/love/` — see `misc/love/download.sh`).
- Package: `JS_RUN="node" LOVE_FILE=<persistent-path>/game.love bash misc/build.sh`.
  Use `bash` (the script has no shebang/exec bit); `JS_RUN` defaults to `deno run`,
  so set `node` if deno is unavailable. Add `nomin` to skip minification. Test
  the result with `love <persistent-path>/game.love`.
- `misc/web/build.sh` is project-specific (hard-coded title and local love.js
  checkout); adjust its paths first.
- Set `CIRCUS_SKIP_TUTORIAL` to any non-empty value (for example
  `CIRCUS_SKIP_TUTORIAL=1 love .`) to skip the guided first show. An empty or
  unset value keeps the tutorial.
- No unit-test framework; verify with scripted replays (below).

## Layout

| Path | Purpose |
| --- | --- |
| `main.lua` | Boot: sets LOVE require path (`src/?.lua;?.lua`), loads `src/main`. |
| `src/main.lua` | Entry: global font, fade helper, BGM, starts loading scene. |
| `src/base/director.lua` | Window/scale, fixed-step loop, input routing, scene switching, replay harness. |
| `src/scene_loading.lua` | Boot scene; loads images one per tick, then runs its callback. |
| `src/scene_circus.lua` | Active circus prototype (rules above). |
| `src/circus_pause.lua` | Pause overlay: particle grayscale mask, stats, placeholder manual, resume. |
| `src/circus_bounds.lua` | Fits the playable collision shape and light placement to the tent art. |
| `src/circus_config.lua` | Tuning data for the circus: timings, ramp curves, weights, physics, layout. |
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
Scripted replays step the same simulation directly and run as fast as possible.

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
REPLAY_SEED=25 REPLAY_SCRIPT=... REPLAY_DIR=... love .
```

- Lines are `<seconds> <action> [args]`. Actions: `move X Y`, `press X Y`,
  `release X Y`, `keydown KEY`, `keyup KEY`, `screenshot NAME.png`.
- The replay advances the fixed simulation directly instead of waiting for
  rendered frames, so it runs as fast as possible. A `screenshot` event stops
  the run for one draw/present so the capture matches that simulation state.
  `REPLAY_SEED` makes random choices reproducible and overrides the boot seed.
- Coordinates are logical 1280×720; keys use LOVE names. Keep lines chronological.
- Screenshots use window resolution; a display is required (`xvfb-run` if
  headless). Real input is disabled while replaying.
- The process quits after the last event and pending screenshots complete.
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
