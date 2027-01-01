# Changelog

## v0.5.0 - More Mouse

The mouse reports of `movy.input` now carry everything the terminal sends: modifier keys, the button held during a drag, and the wheel sideways. The new fields of `Mouse` have defaults and `MouseEvent` has no new values, so existing programs compile unchanged. macOS and Linux; the Windows code is unchanged and never sets the new fields.

### New in `movy.input.Mouse`

- **`shift`, `alt`, `ctrl`** - the keys held with the mouse. Many terminals keep SHIFT with a button for selecting text, kitty and xterm among them, so better not build a function on SHIFT + click alone.
- **`drag`** - true for a `.Move` with a button held; `button` says which one.
- **`wheel_x`** - the wheel sideways: -1 left, 1 right. Its event is `.Move`, as before, so look at `wheel_x` before treating a `.Move` as movement.

### Fixes

- **A click, a release or a wheel step with a modifier held** is no longer reported as a `.Move`. Until now, CTRL + click was lost.
- **Of several mouse movements waiting in a row, only the last is reported, now also with a modifier held.** Movement with a button held, clicks and every wheel step, sideways too, are all still reported.
- **`Manager.handleInputEvent()`** passes the whole mouse event on to the active window, including the new fields.
- **`blender_demo`** no longer leaks the names of its sprites.

### Behavior changes

- **`button` of a `.Move` is 1 or 2 while dragging with the middle or right button.** It was always 0.

## v0.4.3 - The Old Demos Run Again

A bug fix release. Since v0.3.1 a plain `zig build` makes a Debug build, and Debug builds stop at integer overflows that ReleaseFast silently wraps. Several old ones were still in the engine and in the demos. No API changes.

### Fixes

- **`RenderEngine`: a surface completely below or to the right of the output** no longer stops a Debug build. All five render functions that clip had this.
- **`StyledTextBuffer` / `TextWindow`: highlighting a text shorter than the keyword** no longer stops a Debug build. Typing the first character into a `TextWindow` was enough.
- **`Manager.getCenterCoords()`** returns a negative position when the rectangle is larger than the screen, instead of overflowing.
- **`Sprite.deinit()` frees the names of its animations**, and adding an animation under an existing name no longer leaks.
- **Demos and examples:** `simple_game` crashed at start, `stars` after a moment (and did not build on case-sensitive file systems), `win_demo` in an 80x24 terminal. `png_loader` and `layered_scene` did not find their images.

### Behavior changes

- **`movy.input` reports only the last of several mouse movements waiting in a row** (movement without a button held). v0.4.2 stopped throwing input away, so a program that takes a single event per frame fell behind a moving mouse, and its keys with it: ESC could take a second or more. Keys, clicks, the wheel and movement with a button held are all still reported. The best way to read input is a loop, `while (try movy.input.get()) |event|`, once per frame.

## v0.4.2 - No Lost Keys

A bug fix release: `movy.input` no longer loses keys when a frame takes long or keys arrive close together. No API changes. macOS and Linux; the Windows code is unchanged.

### Fixes

- **Keys that pile up during a slow frame all arrive.** `get()` read new bytes over keys it had not handed out yet. New bytes now only go behind the unread ones, and keys and mouse events come out in the order they were sent.
- **Keys right behind each other stay separate.** HOME followed by PAGE DOWN in one read arrived as a single `.Other`, and so did several letters in some cases. Typed text with a `;` and an `m` in it was taken for a broken mouse report and dropped.
- **A sequence that arrives in two parts is put back together** instead of being read as something else.
- **`get()` returns null only when no complete event is left**, so a `while (try movy.input.get())` loop no longer stops early.
- **`getMouse()` leaves keys for `get()`.** An app that only wants the mouse still has to call `get()` now and then, see its doc comment.
- **`detectKittyKeyboard()` keeps what was typed right behind the terminal's reply.**
- **Unknown sequences** (a late device reply, a cursor report) are one `.Other` with the whole sequence, without the rest showing up as typed characters. Numbers out of range in a key or mouse sequence no longer crash a safe build.

### Behavior changes

- **The ESC key arrives slightly later on terminals without the kitty protocol.** There it is the same byte every sequence starts with, so it is handed out by the first `get()` that comes 25 ms or more after it was read: about 2 frames at 60 fps. `get()` itself never waits. With the kitty protocol on, ESC is not delayed.

## v0.4.1 - DiffOutput on slow terminals

A bug fix release: `DiffOutput` no longer leaves parts of the picture missing when the terminal falls behind. No API changes.

### Fixes

- **Rows of a dropped frame are no longer lost** (`.threaded` mode). When a new frame replaced one the terminal had not taken yet, the rows of the replaced frame counted as sent, and whatever was drawn only once (a popup, a dialog, a status line) stayed missing until it changed again. The new frame now carries those rows too, with their current content and without repainting everything. Setting `force_full` after a drop is no longer needed.
- **Non-blocking stdout:** a frame is no longer cut off when the terminal is set to `O_NONBLOCK` (stdin and stdout of a tty share that flag); the write waits for room instead. After any other write error, the next frame repaints everything.
- **`DiffOutput.deinit()` writes a frame that is still waiting** before it returns. Until now, a program that drew one frame and quit could show nothing. On a slow terminal, quitting can take one frame longer.

## v0.4.0 - The Glyph Layer & VideoExport

Text joins the pixel scene. A new, optional `GlyphLayer` holds characters at terminal-cell resolution, kept separate from the half-block pixels and resolved over them at output time, so glow, gradients and trails show through behind text. It plugs into `DiffOutput`, `toAnsi()` and the `Frame` post-fx stack, costs nothing for programs that don't use it, and ships with the `glyph-decrypt` example, a full guide and a headless ANSI-to-PNG tool.

And movy programs can now record themselves: `VideoExport` renders frames on a fixed clock into PNGs - pixels, text and glyphs, with a baked font - and `tools/makevideo.sh` turns them into an mp4 with sound. The new `glyph-reel` showcase uses both.

### New: `GlyphLayer` - text that lives inside the pixel scene

- `movy.GlyphLayer` is an optional, cell-resolution text layer (codepoint + fg + background mode per cell), kept separate from the pixels. `.pixels` cells take their background from the average of the two pixels underneath, so glow, gradients and trails show through behind text; `.solid` cells use their own background. Empty cells render as half-block pixels as before.
- `RenderSurface.glyphs` / `setGlyphs()` - attach a layer to the surface that gets encoded (`screen.output_surface`). `DiffOutput` and `toAnsi()` resolve it at output time; it is not composited by the RenderEngine (debug builds panic in `Screen.render()` if a layer is attached to an input surface). Precedence: pixels < glyphs < `char_map` text.
- `DiffOutput` includes glyph cells in its dirty-row check, so static text over static pixels costs zero bytes, and it keeps skipping fg/bg codes that are already active. Surfaces without a layer run a separately compiled encoder loop - no per-cell cost for pixel-only programs.
- `Frame.setGlyphs()` grades glyph colors in `composite()` (vignette, warmth, flash, tint; no scanline) into the layer's `fg_out` / `bg_out`, never into the authored colors, so persistent text is not graded twice. `Frame.glyphGlow(strength)` and `Frame.gcell(x, y, color)` add glyph light to the glow buffer.
- `DiffOutput.initSize()` creates a DiffOutput for a surface size without a `Screen`.

### New: `VideoExport` - a movy program records itself

- `movy.VideoExport` rasterizes what the terminal would show into an RGB image and writes numbered PNGs (`frame_000000.png`, ...). The cell rules mirror `DiffOutput`: `char_map` text > GlyphLayer glyphs (graded `fg_out`, `.pixels` / `.solid` background) > two half-block pixels; transparent pixels show a configurable `background`.
- Fixed clock: `time()` returns `frame_n / fps` - drive the program with it and every frame is rendered, none dropped, independent of export speed.
- Text is drawn from fonts baked into cell-sized 8-bit alpha bitmaps: **JetBrains Mono** (default, `video_export.default_font`, SIL OFL 1.1) and **DejaVu Sans Mono** (the closest match to macOS Menlo), each at 19x38 px (1080p: 100x28 cells -> 1900x1064, square 19x19 half-block pixels, pads to 1920x1080 without rescaling) and 10x20 px. ASCII plus common extras (`·`, arrows, box drawing, shapes, accented letters). Block elements (U+2580..259F) and braille are drawn procedurally to fill the cell.
- `init()` creates the output directory and removes stale `frame_NNNNNN.png` files, so a shorter export never leaves old frames for ffmpeg to pick up.
- API: `init(allocator, cols, rows, opts)`, `writeFrame(surface)`, `rasterize(surface)`, `savePng(path)`, `time()`; `video_export.atlas(font, cell)` for the baked fonts. No new dependencies (movy's bundled lodepng; `exe.linkLibC()`).

### New tools: `tools/makevideo.sh`, `tools/bakefont.py`

- `makevideo.sh FRAMES_DIR OUT.mp4 [--audio FILE] [--offset MS] [--fps N] [--size WxH | --native] [--crf N]` - frames (+ optional audio track, AAC) to H.264 via ffmpeg, padded to 1920x1080 by default. `--offset` shifts the audio against the video in milliseconds, sample-accurate.
- `bakefont.py FONT.ttf NAME CELL_W CELL_H OUT_DIR` - bakes any monospace TTF into a VideoExport font (Python 3 + Pillow, any OS): auto-fit point size, terminal placement, a preview sheet to check.

### New example: `glyph-reel`

The v0.4.0 showcase, a ~40s timeline on the GlyphLayer and Frame paths: the news decrypts behind a scanner beam, the logo rises from below the frame, a `.solid` bar fades in, a glyph storm throws text off the wave crests, VideoExport decrypts behind a reverse beam with a `REC` timecode, a v0.3.0 recap, and a closing card. `export` records it with VideoExport (`zig build run-glyph-reel -- export`, then `tools/makevideo.sh export glyph-reel.mp4`). Also `once` (play once, hold the card), `wide` (120x20 banner), `pal <aurora|decrypt|ember>`, and `shot <sec>` for headless frames.

### Docs

- New guide [doc/VideoExport.md](./doc/VideoExport.md): the workflow, options and fonts, cell rules, stale frames, audio sync, performance, and a quick reference.
- New guide [doc/GlyphLayer.md](./doc/GlyphLayer.md): the workflow, background modes, persistence and precedence, Frame grading and glyph glow, performance, the headless dev loop, and a quick reference.
- README: a *Glyph Layer* section with a code sample, and the glyph-decrypt screenshot.

### New example: `glyph-decrypt`

A decrypt-style text reveal on a GlyphLayer over a Frame scene: characters scramble, lock in with a flash of glow, hold, and dissolve, while a drifting color field and a scanner beam show through behind them. `zig build run-glyph-decrypt -- shot 0.5 out.ans` writes one frame's ANSI headlessly.

### New tool: `tools/ansi2html.py`

Renders a movy ANSI stream (`toAnsi()` or `DiffOutput`: truecolor SGR plus cursor movement) to HTML, and with `--png` to a screenshot via headless Chrome - the headless way to look at GlyphLayer text, which `Frame.savePng()` cannot draw.

## v0.3.1 - Modifier Keys, Scanline Mask & the logo-morph Banner

A point release focused on input. `Key` now carries `shift` / `alt` / `ctrl` flags, Ctrl+ and Alt+ chords get their own key types, and F-key / Insert coverage is completed. `Frame` gains a per-pixel scanline exemption for HUD text, the build switches to the standard `-Doptimize` option, and the README's neon banner ships as a runnable example.

### New: modifier flags on `Key` (`movy.input`)

- `Key.shift`, `Key.alt`, `Key.ctrl` (all default `false`) - set on keys whose *type* does not already encode the modifier. Only kitty / xterm modifier-parameter forms (`CSI 1;3A`, `CSI 20;3~`, `CSI 32;2u`) can set them; bare legacy sequences carry no modifier field and stay `false`.
- **Arrows / Home / End** carry `alt` - `CSI 1;3A` (Alt+Up) used to arrive indistinguishable from a bare Up. Ctrl and Shift arrows keep their dedicated `Ctrl*` / `Shift*` types (the flags are a restatement there). The `CSI 1;3x` form is also parsed on the legacy (non-kitty) path.
- **F-keys** carry `alt` / `ctrl` / `shift` - Alt+F9 (`CSI 20;3~`), Ctrl+F5, Shift+F6, Alt+F1 (`CSI 1;3P`) - the same grammar on kitty and xterm.
- **Named keys** (Backspace, Delete, Enter, Escape, Tab, Insert) carry them too on kitty CSI-u - Shift+Backspace no longer arrives as a plain Backspace.
- **Shift+Space** - `Key.shift` on a `.Char` key (kitty only; legacy input physically cannot tell it from a bare space, both are one `0x20` byte).

### New: `KeyType.CtrlChar` and `KeyType.AltChar`

- `.CtrlChar` - Ctrl + any printable (kitty CSI-u, and on legacy terminals every C0 control byte). `sequence` holds the **lowercase character itself**, never the control byte - so Ctrl+`-` / Ctrl+`=` work, not only letters. `.CtrlC` keeps its dedicated type.
- `.AltChar` - Alt + any printable (kitty CSI-u only - legacy input spells Alt as an ESC prefix, which no parser can tell from a real Escape followed by typing). `sequence` holds the lowercase character; `shift` carries the other half of Alt+Shift+X, because the protocol reports the base codepoint.
- Both get their own type on purpose: a chord is a *command*, and a consumer that routes `.Char` into a text field or a piano must never see it.
- Ctrl+Alt combos stay `.Other`.

### New: more keys

- `KeyType.Insert` (`CSI 2~`) - previously landed on `.Other`.
- **F1-F4 in every spelling:** kitty's `CSI 1;mods {P,Q,S}` and `CSI 13~` (F3), the xterm legacy `CSI 11~`..`14~`, and the parameterless `CSI P` / `Q` / `S`.

### New: `Frame.scanline_mask` - per-pixel CRT-stripe exemption

- `slpx(x, y)` / `slrect(x, y, w, h)` mark pixels that keep full brightness on odd rows in `composite()`, so HUD-class text stays legible above a strong scanline. Every other grade (vignette / warmth / flash / tint) still applies.
- The mask is a **per-frame transient**: `beginFrame()` clears it, so drawing code re-marks while stamping each frame.

### New example: `logo-morph`

The looping neon banner from the README as a runnable, multi-file example of the Frame neon-render path: the logo is rebuilt every frame from its own grayscale pixels, a flare beam sweeps across it energizing and scattering what it touches, a magenta *ignite* beat fires shockwave rings, and everything settles back to the clean logo. All the trails and bloom come from the Frame's persistent glow buffer - no per-object bookkeeping.

```sh
zig build run-logo-morph          # ESC / q quits
zig build run-logo-morph -- shake # add a screen shake on the ignite beat
```

Needs a terminal of at least 120x20 cells. See [examples/logo-morph](./examples/logo-morph/) for the walkthrough.

### Build

- `build.zig` now uses the standard `b.standardOptimizeOption(.{})` - **Debug by default**, `-Doptimize=ReleaseFast` for the fast build. It was a hard-coded `ReleaseFast` for years; a Debug build keeps the safety checks (leak detection etc.) that the hard-coded mode hid. Dependents pass their own mode through `b.dependency("movy", .{ .target = target, .optimize = optimize })`.

### Behavior changes

- **`KeyType` grew three values** (`CtrlChar`, `AltChar`, `Insert`). An exhaustive `switch (key.type)` without an `else` arm will fail to compile until the new values are handled - add `.CtrlChar, .AltChar, .Insert =>` arms or an `else => {}`.
- **Legacy (non-kitty) terminals:** C0 control bytes (Ctrl+A..Z, except `^C` / `^H` / `^I` / `^J` / `^M` which keep their types) now arrive as `.CtrlChar` carrying the letter, instead of `.Char` carrying the raw control byte.
- **Build mode:** movy no longer forces `ReleaseFast` on itself. A dependent building in Debug now gets a Debug movy (slower render loop, full safety checks) - pass `.optimize = .ReleaseFast` to the dependency if you want the old behavior.

### Fixes

- `demos/mouse_demo` handles the new `.CtrlChar` / `.AltChar` / `.Insert` key types (its exhaustive switch no longer breaks the default `zig build`); chords are shown but not routed into the text window.

### Documentation

- README: new neon banner (rendered by logo-morph) with a tip linking to the example; the performance-suite section and the gallery call-to-action were trimmed.
- `examples/README.md` lists logo-morph.

## v0.3.0 - Frame Rendering & the Neon-Render Layer

A new, game-focused rendering path lands alongside the existing surface-compositing pipeline. Draw into a single float framebuffer and get glow/bloom plus a CRT post-fx stack essentially for free, then push it to the terminal at 60fps with the new diffing output.

### New: Frame rendering path (`movy.Frame`)

A float framebuffer (built on `RenderSurface`) with two layers and its own post-processing stack - the "neon-render layer".

- **Two layers:** a `solid` layer for opaque colors (rewritten each frame) and a `glow` layer that is *additive and persistent* - each `beginFrame()` blurs and decays it, then the frame's emissions are added on top. Still objects bloom; moving objects leave neon trails, with no per-object bookkeeping.
- **`composite()` post-fx stack:** `clamp(solid + glow)` -> vignette -> scanline -> warmth -> flash -> tint, written into an owned `RenderSurface` that `Screen` / `DiffOutput` consume.
- **Draw API:** `px`, `rect`, `rectOutline`, `hline`, `vline`, `shadeRect` (solid) and `gpx`, `grect`, `ghline`, `gvline`, `gring` (additive glow).
- **Tunable fields** (set any time): `glow_decay`, `glow_blur`, `scanline_mul`, `vignette_amt` (via `setVignette()`), plus grading state `warmth`, `flash` / `flash_col`, and `tint`.
- **Headless dev loop:** `savePng()` writes the composited frame to a nearest-upscaled PNG (uses movy's bundled lodepng; requires `exe.linkLibC()`), so visuals can be iterated without a real terminal.

Exposed as `movy.Frame` (and `movy.render.Frame`).

### New: linear float color (`movy.color.V3`)

- `V3{ r, g, b }` - linear float color, 0..1 nominal (may exceed 1.0 while light accumulates, which is what makes glow bloom).
- Helpers: `v3(r, g, b)` constructor, `add` / `scale` / `mul` / `lerp`, `toRgb()` / `fromRgb()`, and `WHITE_F` / `BLACK_F` constants.

### New: high-throughput terminal output (`movy.DiffOutput`)

A faster, drop-in replacement for `screen.output()`.

- **Dirty rows:** each terminal row is compared against the previous frame; unchanged rows cost zero bytes, and already-active fg/bg codes are never re-sent.
- **`.threaded` mode:** a background writer thread owns the blocking `write()` with a latest-wins mailbox - the render loop never stalls; if the terminal can't keep up, a frame is dropped instead of freezing the app. Essential under tmux / ssh.
- `force_full` repaints everything (e.g. after an external clear).

```zig
var dout = try movy.DiffOutput.init(allocator, &screen, .threaded);
defer dout.deinit();
// after screen.render() and any text overlays:
try dout.output(&screen);
```

### New: kitty keyboard protocol input

`movy.input` now speaks the [kitty keyboard protocol](https://sw.kovidgoyal.net/kitty/keyboard-protocol/), delivering real key **press / repeat / release** events on supporting terminals (kitty, ghostty, wezterm, foot, recent iTerm2). Legacy terminals are unaffected and keep reporting `.Press`.

- `enableKittyKeyboard()` / `disableKittyKeyboard()` - push/pop the protocol flags (call after entering the alternate screen).
- `detectKittyKeyboard(timeout_ms)` - autodetect support via a `CSI ? u` + Primary Device Attributes handshake (no fixed sleep in the common case).
- `Key.event` is now a `KeyEvent` (`.Press`, `.Repeat`, `.Release`).

### New demo: `frame-game`

A complete, copy-able neon platformer that exercises the whole new path - `Frame` glow/bloom, `V3` color, 60fps `DiffOutput`, and kitty input - alongside sub-pixel platformer physics, pixel-stepped tile collision, a follow camera with screen shake, and the headless `--shot` PNG dev loop.

```sh
zig build run-frame-game                         # play
zig build run-frame-game -- --shot 160 out.png   # headless: render 160 frames to a PNG
```

See [demos/frame-game](./demos/frame-game/) for a full walkthrough.

### Documentation

- README restructured: the rendering concepts are now split into the **two rendering paths** (Compositing and Frame), with a comparison table and an explicit frame-game callout.

## v0.2.3 - Scaling and Rotation

## RenderSurface Scaling

### New Features

**Image scaling with multiple algorithms:**
- `scale(allocator, new_w, new_h, algorithm)` - Scale to new dimensions, returns new surface
- `scaleInPlace(allocator, new_w, new_h, algorithm)` - Scale and replace current surface
- Four algorithms: none (truncate), nearest_neighbor, bilinear, bicubic
- Two modes: clip (stay within bounds) or autoenlarge (resize to fit)

**New examples:**
- `scale_algorithms.zig` - Compare all 4 algorithms side-by-side
- `scale_updown.zig` - Interactive upscaling demonstration
- `scale_animation.zig` - Pulsing asteroid animation (10% to 120%)

### API Additions

- `ScaleMode` enum: clip, autoenlarge
- `ScaleAlgorithm` enum: none, nearest_neighbor, bilinear, bicubic
- Both enums accessible via `movy.core.ScaleMode` and `movy.core.ScaleAlgorithm`

## RenderSurface Rotation

### New Features

**Image rotation with multiple algorithms:**
- `rotate(allocator, angle_radians, algorithm)` - Rotate to new angle, expands surface to fit
- `rotateInPlace(allocator, angle_radians, center_x, center_y, mode, algorithm)` - Rotate around custom center
- `rotateInPlaceCentered(allocator, angle_radians, mode, algorithm)` - Convenience wrapper for centered rotation
- `createFromPngRotated(allocator, path, angle_radians, algorithm)` - Load and rotate PNG in one call
- Two algorithms: nearest_neighbor (fast, with 90-degree optimizations), bilinear (smooth)
- Two modes: clip (stay within bounds) or autoenlarge (resize to fit rotated bounds)
- Helper functions: `degreesToRadians()` and `radiansToDegrees()`

**New examples:**
- `rotate_animation.zig` - Continuous 360-degree spinning asteroid
- `rotate_angles.zig` - Compare rotation at 6 angles (0, 45, 90, 135, 180, 270) with both algorithms
- `rotate_interactive.zig` - User-controlled rotation with arrow keys, algorithm/mode toggling

### API Additions

- `RotateMode` enum: clip, autoenlarge
- `RotateAlgorithm` enum: nearest_neighbor, bilinear
- Both enums accessible via `movy.core.RotateMode` and `movy.core.RotateAlgorithm`
- Angle conversion helpers: `RenderSurface.degreesToRadians()` and `RenderSurface.radiansToDegrees()`

### Performance Features

- Optimized fast paths for 90-degree multiples (0, 90, 180, 270) using direct pixel copying
- Nearest neighbor algorithm preserves pixel art aesthetics and hard edges
- Bilinear algorithm provides smooth interpolation with 2x2 neighborhood sampling

### Documentation

- **doc/RenderSurface.md** - Added comprehensive "Rotation" chapter with examples and performance guidance

## Screen API Cleanup

### Breaking Changes (No Code Impact)

**Removed deprecated Screen functionality:**
- Removed `sprites` and `sub_screens` fields from Screen struct
- Removed `addSprite()` function
- Removed `renderWithSprites()` function

### Streamlined Workflow

The Screen API now follows a single, consistent pattern:

1. `renderInit()` - Clear the surface list
2. `addRenderSurface(allocator, surface)` - Add surfaces to render
3. `render()` or `renderWithAlpha()` - Composite all surfaces
4. `output()` - Print to terminal

Surfaces can come from:
- Sprites: `sprite.getCurrentFrameSurface()`
- Effect chains: `effect_context.output_surface`
- Plain surfaces: any `RenderSurface` object

### Documentation Updates

- **doc/Screen.md** - Added "Working with Screen: The Core Workflow" section clarifying the rendering pattern

## Build System

- Removed legacy examples build configuration from build.zig

## v0.2.2 - New Sprite split functions, doc update, tests

### New Documentation

Two new comprehensive documentation guides added:

**`doc/Animation.md`**
- IndexAnimator: frame cycling with loop modes (.once, .loopForward, .loopBackwards, .loopBounce)
- TrigWave: stateful wave generators for motion, pulsing, and 2D movement
- Trig functions: pure sine/cosine calculations
- Easing: smooth transitions with ease-in/out curves
- Includes code examples and references to `demos/blender_demo.zig`

**`doc/Colors.md`**
- Bootstrap-inspired color palette (11 color families, shades 100-900)
- Color constants: `movy.color.BLUE`, `movy.color.RED`, etc.
- Utility functions: `fromHtml()`, `brighter()`, `darker()`, and fast variants
- Practical examples for themes, hover states, and dynamic color adjustment

Both guides added to `doc/README.md` in "Available Documentation" section.

---

## Sprite Split Functions - Enhanced Sprite Sheet Support

### New Functions

Three new sprite splitting functions added to `Sprite` for handling different sprite sheet layouts:

#### 1. `splitByHeight()` - Vertical Splitting

Splits sprite sheets arranged vertically (top-to-bottom):

```zig
pub fn splitByHeight(
    self: *Sprite,
    allocator: std.mem.Allocator,
    split_height: usize,
) !void
```

**When to use:**
- Vertically-stacked animation frames
- Sprite sheets organized in columns
- Similar to `splitByWidth()` but for vertical layouts

**Example:**
```zig
var sprite = try movy.Sprite.initFromPng(allocator, "vertical_sheet.png", "sprite");
try sprite.splitByHeight(allocator, 16);  // Split into 16-pixel tall frames
```

#### 2. `splitByWH()` - Grid-based Splitting

Splits sprite sheets in a grid pattern (left-to-right, then top-to-bottom):

```zig
pub fn splitByWH(
    self: *Sprite,
    allocator: std.mem.Allocator,
    split_width: usize,
    split_height: usize,
) !void
```

**When to use:**
- Sprite sheets with multiple rows and columns
- Character animation sheets with walk cycles, attacks, etc.
- Any grid-organized sprite sheet

**Example:**
```zig
// 64x48 sprite sheet containing 4 frames in a 2x2 grid
var sprite = try movy.Sprite.initFromPng(allocator, "grid_sheet.png", "sprite");
try sprite.splitByWH(allocator, 32, 24);  // Creates 4 frames of 32x24
```

#### 3. `splitByWHOffset()` - Grid Splitting with Border Offset

Grid splitting that skips border/header areas before extracting frames:

```zig
pub fn splitByWHOffset(
    self: *Sprite,
    allocator: std.mem.Allocator,
    split_width: usize,
    split_height: usize,
    left_offset: usize,
    top_offset: usize,
) !void
```

**When to use:**
- Sprite sheets with text headers or metadata borders
- Grid sprite sheets with padding/margins
- Any sheet where frame data doesn't start at (0, 0)

**Example:**
```zig
// Sprite sheet with 4-pixel border on all sides
var sprite = try movy.Sprite.initFromPng(allocator, "bordered_sheet.png", "sprite");
try sprite.splitByWHOffset(allocator, 16, 16, 4, 4);  // Skip 4px border
```

### Behavior

All split functions follow the same pattern as the existing `splitByWidth()`:

- **Frame[0]** remains the original full sprite sheet
- **Frame[1..N]** are the extracted animation frames
- Animations should start at index 1, not 0
- All data is copied: `color_map`, `shadow_map`, and `char_map`
- Sprite dimensions (`w`, `h`) are updated to frame size

### Validation

All functions validate input dimensions:
- Zero-size dimensions return `error.InvalidDimensions`
- Non-evenly-divisible dimensions return `error.InvalidDimensions`
- Offset functions verify at least one frame fits after the offset

### Testing

Comprehensive test suite added with 7 test cases covering:
- Vertical splitting with multiple frames
- Edge pixel accuracy (off-by-one error detection)
- Grid splitting in 2x2 and 2x2 configurations
- Edge boundary correctness
- Border offset handling
- Invalid dimension validation
- Character map (`char_map`) preservation

**Run tests:**
```bash
zig build test
```

All tests verify pixel-perfect accuracy including edge cases, ensuring correct data extraction from sprite sheets.

### Documentation

Updated `doc/Sprite.md`:
- Added note about additional split functions in "Splitting Sprite Sheets" section
- Updated "Core Functions" quick reference table with new functions

### API Summary

| Function | Layout | Use Case |
|----------|--------|----------|
| `splitByWidth(w)` | Horizontal strip | Left-to-right frames |
| `splitByHeight(h)` | Vertical strip | Top-to-bottom frames |
| `splitByWH(w, h)` | Grid | Multi-row/column sprite sheet |
| `splitByWHOffset(w, h, left, top)` | Grid with border | Sprite sheet with headers/padding |

### Files Modified

- `src/graphic/Sprite.zig` - Added 3 functions and 7 test cases
- `doc/Sprite.md` - Updated documentation

---

## IndexAnimator Tests - Comprehensive Test Coverage

### Testing Infrastructure

Added comprehensive test suite for `IndexAnimator` to ensure correct stepping logic across all loop modes and edge cases.

**Test Coverage (11 test cases):**

1. **`.once` mode:**
   - Advances from start to end and stops
   - Sets `once_finished` flag correctly
   - Works with reverse ranges (start > end)
   - Handles single-frame case (start == end)

2. **`.loopForward` mode:**
   - Cycles from start to end, wraps to start
   - Works with both forward and reverse ranges
   - Continues cycling indefinitely

3. **`.loopBackwards` mode:**
   - Starts at start, cycles backward to end
   - Wraps correctly
   - Works with reverse ranges

4. **`.loopBounce` mode:**
   - Bounces between start and end
   - Direction field toggles at boundaries
   - Works with reverse ranges
   - Handles single-frame edge case

5. **Edge cases:**
   - Multiple complete cycles
   - Forward and reverse ranges
   - Single-frame animations

**Run tests:**
```bash
zig build test
```

All tests verify pixel-perfect stepping behavior ensuring animations work correctly in all scenarios.

### Files Modified

- `src/animation/IndexAnimator.zig` - Added 11 comprehensive test cases

---

## v0.2.1 - memcpy() performance improvements, documentation

- replaced hot copy loops with memcpy

Alpha/Transparency Control Functions
- Added RenderSurface.setAlpha(alpha: u8) - Sets opacity for all non-transparent pixels in a surface
- Added Sprite.setAlphaCurrentFrameSurface(alpha: u8) - Convenience function to set alpha on current sprite frame

New Examples
- sprite fading
- sprite animation
- sprite pool

New Documentation
- Screen
- Sprite

Performance Suite now covers render method comparisons


## v0.2.0 - Alpha Blending

In v0.2.0, movy adds a rendering capability that was long overdue: **true alpha blending**. This release implements Porter-Duff alpha compositing, enabling semi-transparent surfaces, smooth fade effects, and layered visual compositions with real transparency. Alongside this core feature, the entire documentation structure has been overhauled to provide comprehensive learning resources for developers new to movy.

## What's New

### Porter-Duff Alpha Compositing

The rendering engine now supports **full alpha blending** using the Porter-Duff "over" operator, enabling true semi-transparent effects. This is a fundamental upgrade to how movy handles transparency.

**Previous behavior:**
- Binary transparency only (shadow_map != 0 meant fully opaque)
- No support for semi-transparent surfaces
- Fade effects required workarounds / RenderEffect engine

**New capability:**
- True alpha blending with 0-255 opacity levels
- Semi-transparent overlays (glass effects, shadows, UI elements)
- Smooth fade-in/fade-out effects
- Layered compositions with variable transparency

### New Rendering Functions

Two new compositing functions added to `RenderEngine`:

#### 1. `renderWithAlphaToBg()` - **RECOMMENDED**

Optimized alpha blending for opaque backgrounds (the most common use case):

```zig
pub fn renderWithAlphaToBg(
    surfaces_in: []const *movy.core.RenderSurface,
    out_surface: *movy.core.RenderSurface,
) void
```

**When to use:**
- Standard rendering with transparency effects
- Fading sprites (fade-in, fade-out)
- Glass-like overlays
- Shadows and lighting effects
- **Any time your background is opaque (α=255)**

**Performance:** Optimized for the common case where background alpha is always 255.

#### 2. `renderWithAlpha()` - General Compositing

Full Porter-Duff compositing with variable background alpha:

```zig
pub fn renderWithAlpha(
    surfaces_in: []const *movy.core.RenderSurface,
    out_surface: *movy.core.RenderSurface,
) void
```

**When to use:**
- Pre-compositing surfaces before final render
- Working with semi-transparent backgrounds
- Complex multi-pass rendering pipelines

**Performance:** Slightly slower due to full Porter-Duff formula with variable background alpha.

#### 3. `screen.renderWithAlpha()` - Convenience Method

High-level rendering function added to `Screen`:

```zig
pub fn renderWithAlpha(self: *Screen) void
```

**What it does:**
- Calls `RenderEngine.renderWithAlphaToBg()` internally
- Composites all added surfaces with alpha blending
- Uses the screen's output surface as background

**When to use:**
- Standard application rendering with transparency
- Simplifies the common workflow of adding surfaces and rendering with alpha
- Recommended for most use cases requiring transparency

**Example:**
```zig
try screen.renderInit();
try screen.addRenderSurface(allocator, sprite_surface);
screen.renderWithAlpha();  // Composite with alpha blending
try screen.output();
```

### Technical Implementation

**Alpha Mode:** Straight (non-premultiplied) alpha
- RGB values are independent of alpha
- Matches PNG file format directly
- `shadow_map` values: 0 = transparent, 255 = opaque

**Math:** Integer-only operations with type widening
- No floating-point arithmetic
- Type progression: u8 → u16 → u32

**Optimizations:**
- Fast paths for α=0 (fully transparent) and α=255 (fully opaque)
- Inline blending functions for performance
- Minimal branching in hot loops

**Formula (Porter-Duff "over" operator):**

For `renderWithAlphaToBg()` (background opaque):
```
C_out = (C_fg × α_fg + C_bg × (255 - α_fg)) / 255
```

For `renderWithAlpha()` (variable background):
```
α_out = α_fg + α_bg × (255 - α_fg) / 255
C_out = (C_fg × α_fg + C_bg × α_bg × (255 - α_fg) / 255) / α_out
```

### Code Example

```zig
const movy = @import("movy");

// Create semi-transparent red sprite
var sprite = try movy.RenderSurface.init(allocator, 20, 20, red);
for (sprite.shadow_map) |*alpha| {
    alpha.* = 128;  // 50% opacity
}

// Blend onto opaque background
var surfaces = [_]*movy.RenderSurface{sprite};
movy.render.RenderEngine.renderWithAlphaToBg(&surfaces, output);

// Result: Dark red (128, 0, 0) from 50% blend
```

See `examples/alpha_blending.zig` for a complete working example.

---

## Documentation

The documentation has been completely restructured:

### 1. Guides (`doc/`)

In-depth documentation on core concepts:

- **[RenderSurface.md](./doc/RenderSurface.md)**
  - Creating surfaces with `init()` and `createFromPng()`
  - Understanding color_map, shadow_map, char_map
  - Text rendering with `putStrXY()` and `putUtf8XY()`
  - **Critical detail:** Text must be on even y-coordinates
  - Integration with Screen

- **[RenderEngine.md](./doc/RenderEngine.md)**
  - All rendering functions explained
  - When to use each render mode
  - Alpha blending mathematics
  - Performance considerations
  - Decision trees for choosing functions

### 2. Examples (`examples/`)

Four focused code examples demonstrating specific features:

| Example | Demonstrates | Run Command |
|---------|--------------|-------------|
| `basic_surface.zig` | Surface creation, text rendering, Unicode | `zig build run-basic_surface` |
| `alpha_blending.zig` | 50% transparent sprite with Porter-Duff | `zig build run-alpha_blending` |
| `layered_scene.zig` | Multi-layer composition with z-ordering | `zig build run-layered_scene` |
| `png_loader.zig` | Loading PNG files with alpha channels | `zig build run-png_loader` |

Each example is commented, and runnable.

### 3. Demos (`demos/`)

Complete working programs showing real-world usage:

- **stars.zig** - Animated starfield with 60 FPS control
- **simple_game.zig** - Game starter template
- **mouse_demo.zig** - Interactive input with UI Manager
- **win_demo.zig** - Multiple windows with themes
- **mplayer.zig** - Video playback (requires `-Dvideo=true`)

See **[demos/README.md](./demos/README.md)** for detailed descriptions.

### Legacy Examples

Previous examples moved to `examples/legacy/` to maintain compatibility:
- sprite_frame_animation, keyboard, mouse, keyboard_mouse
- sprite_fade, sprite_fade_chain, sprite_fade_chain_pipeline
- render_effect_chain, index_animator_print_idx

Run with: `zig build run-legacy-{name}`

---

## Testing Infrastructure

New testing system for render engine validation:

### Test Coverage

**7 comprehensive test blocks** in `RenderEngine.zig`:

1. **Binary transparency** - Legacy render() mode
2. **Alpha compositing (general)** - renderWithAlpha() validation
3. **Alpha compositing (to background)** - renderWithAlphaToBg() optimization
4. **Edge cases** - Zero alpha, full alpha, empty inputs
5. **Z-ordering** - Correct layering with alpha blending
6. **Porter-Duff formula** - Mathematical correctness
7. **Performance characteristics** - Fast path verification

### Running Tests

```bash
zig build test
```

Tests verify:
- Correct color blending at various opacity levels
- Fast path optimizations (α=0, α=255)
- Edge case handling
- Z-index ordering with transparency
- Mathematical accuracy of Porter-Duff formula

---

## Build System & PNG Loading

### Video Support Parameter

Build system now accepts `-Dvideo=true` for FFmpeg integration:

```bash
zig build              # Core movy only
zig build -Dvideo=true # Include movy_video (requires FFmpeg/SDL2)
```

### PNG Alpha Channel Loading

`RenderSurface.createFromPng()` now correctly loads alpha channels:

- Reads RGBA32 PNG data via lodepng
- Automatically populates `shadow_map` with alpha values (0-255)
- Enables direct use of PNG transparency in movy

**Before:**
- Alpha channel was ignored or incorrectly loaded

**After:**
- Alpha values directly mapped to shadow_map
- PNG transparency "just works"

---

## Performance Considerations

### Rendering Mode Comparison

| Mode | Use Case | Performance | Alpha Support |
|------|----------|-------------|---------------|
| `render()` | Legacy binary transparency | **Fastest** | Binary (0 or 255) |
| `renderWithAlphaToBg()` | Standard alpha blending | Fast | Full (0-255) |
| `renderWithAlpha()` | Complex compositing | Moderate | Full (0-255) |

### When to Use Each Function

**Use `render()` when:**
- You don't need semi-transparency
- Performance is critical
- Working with opaque sprites only

**Use `renderWithAlphaToBg()` when:**
- You need fade effects
- Working with semi-transparent sprites
- Background is opaque (most common case)

**Use `renderWithAlpha()` when:**
- Pre-compositing surfaces
- Background itself is semi-transparent
- Building complex multi-pass pipelines

### Performance Notes

- Alpha blending adds minimal overhead for opaque pixels (α=255 fast path)
- Fully transparent pixels (α=0) are skipped entirely
- Integer math ensures predictable performance (no floating-point overhead)
- Type widening to u32 prevents overflow without branches

---

### Example: Adding Fade Effect

**Before (binary transparency):**
```zig
screen.render();  // Uses RenderEngine.render() internally
```

**After (with fade effect):**
```zig
// Set opacity on your sprites
sprite.shadow_map[i] = fade_alpha;  // 0-255

// Use alpha-aware rendering
var surfaces = [_]*movy.RenderSurface{sprite};
movy.render.RenderEngine.renderWithAlphaToBg(&surfaces, screen.output_surface);
```

---

## API Changes

### New Public Functions

**`RenderEngine`** (`src/render/RenderEngine.zig`):
- `renderWithAlphaToBg()` - Alpha blending for opaque backgrounds
- `renderWithAlpha()` - Full Porter-Duff compositing

### New Private Helper Functions

**Inline blending functions** (internal use only):
- `blendChannelGeneral()` - General Porter-Duff channel blend
- `blendPixelGeneral()` - RGB pixel blend with variable background alpha
- `blendChannelToBg()` - Optimized blend to opaque background
- `blendPixelToBg()` - Optimized RGB blend to opaque background

---

## v0.1.0

# Performance Optimization - movy v0.1.0

In v0.1.0, I finally took the time to address the main bottleneck in the rendering pipeline: the excessive use of `std.fmt.bufPrint` in `RenderSurface.toAnsi()`. This function is responsible for converting pixel data into ANSI terminal escape sequences and is called for every frame, making it critical to overall performance.

## Results Summary

The result is a **5.5x speedup** on 64x64 sprites!

### Performance Comparison (64x64 Sprite)

#### Before Optimization
```
Time per iteration:  58.48 µs
Throughput:          70.04 MP/sec
```

#### After Optimization
```
Time per iteration:  10.68 µs
Throughput:         383.53 MP/sec

Speedup:            5.5x faster (447% improvement)
```

## Full Performance Comparison Table

Performance improvements across all tested sprite sizes:

| Sprite Size | Before (µs) | After (µs) | Speedup | Before (MP/s) | After (MP/s) |
|-------------|-------------|------------|---------|---------------|--------------|
| 10x10       | 1.55        | 0.29       | **5.3x** | 64.60         | 339.90       |
| 20x20       | 5.84        | 1.17       | **5.0x** | 68.48         | 341.59       |
| 40x40       | 22.76       | 4.78       | **4.8x** | 70.30         | 334.92       |
| 64x64       | 58.48       | 10.68      | **5.5x** | 70.04         | 383.53       |
| 80x80       | 90.06       | 18.55      | **4.9x** | 71.06         | 345.01       |
| 100x100     | 140.74      | 28.55      | **4.9x** | 71.05         | 350.21       |
| 200x200     | 563.13      | 111.77     | **5.0x** | 71.03         | 357.89       |

**Average speedup: 5.1x across all sprite sizes**

## Technical Details

**Optimization:** Replaced `std.fmt.bufPrint` with manual RGB formatting using direct digit conversion.

**Impact:**
- Eliminated format string parsing overhead
- Removed function call overhead in hot path
- Maintained exact same output format

**Location:** `src/core/RenderSurface.zig` - Added inline `formatFgColor()` and `formatBgColor()` helper functions.

## What This Means

This optimization enables significantly more complex terminal graphics! The rendering pipeline can now handle:
- More sprites per frame at 60 FPS
- Larger screen sizes with less overhead
- More complex effect chains without performance degradation

---

## v0.0.4, 0.0.5 

<img width="895" height="423" alt="image" src="https://github.com/user-attachments/assets/e233388d-b858-4c41-8c63-d2639f594f1e" />


# MOVY Performance Suite

I built this to be able to trace down and measure performance bottlenecks / -improvements.  

The performance suite tests three critical parts of the MOVY rendering pipeline: ANSI conversion, sprite rendering, and the combined render-to-ANSI flow. It runs 100-thousands of iterations, collects detailed metrics, and generates an interactive visualization dashboard so you can actually see what's going on.

## Quick Start

Run the full test suite:

```bash
zig build perf-runner
```

This takes a few minutes (it runs 100,000 iterations by default). When it's done, you'll get:
- JSON files with raw performance data in `perf-results/<timestamp>/`
- An automatically generated HTML dashboard at `perf-results/index.html`

Open the dashboard:

```bash
open perf-results/index.html
# or click in your file manager
```

You'll see a retro synthwave-themed dashboard with interactive charts showing throughput, and performance profiles across different sprite sizes and rendering configurations.

## What Gets Tested

The suite runs three test types, each targeting a specific part of the rendering pipeline:

### 1. RenderSurface.toAnsi
Tests ANSI conversion performance-how fast we can convert raw pixel data into terminal escape sequences.

**Tests sizes:** 10x10, 25x25, 50x50, 64x64, 100x100, 150x150, 200x200

**Why it matters:** ANSI conversion is our main bottleneck. Every frame needs to be converted before it hits the terminal, so this needs to be fast. The test shows how conversion time scales with sprite size.

### 2. RenderEngine.render_stable
Tests static (not moving / animating) sprite rendering performance-compositing multiple sprites into a single output surface.

**Tests configurations:**
- Square outputs: 64x64, 96x96, 128x128, 160x160, 192x192, 256x256
- 16:9 horizontal: Various widescreen sizes
- 9:16 vertical: Portrait-oriented sizes

**Why it matters:** This is the core rendering loop. It handles z-ordering, alpha blending, and pixel composition. Understanding how it scales across different output sizes and aspect ratios helps optimization.

### 3. RenderEngine.render_stable_with_toAnsi
Tests the full pipeline-render sprites AND convert to ANSI in one measurement.

**Uses same configurations as render_stable**

**Why it matters:** This is what happens in practice. Every frame needs both rendering and ANSI conversion, so measuring them together shows the true end-to-end performance. Comparing this with the individual tests reveals overhead and bottlenecks.

## Directory Structure

```
perf-tst/
├── README.md              # You are here
├── runner.zig             # Test orchestrator
├── html_generator.zig     # Builds the visualization dashboard
├── html_gen_main.zig      # Standalone HTML regeneration tool
├── types.zig              # Shared data structures
├── json_writer.zig        # JSON output formatting
├── tests/                 # Individual test implementations
│   ├── toAnsi_test.zig
│   ├── render_stable_test.zig
│   └── render_stable_with_toAnsi_test.zig
├── web-assets/            # Dashboard templates and styling
│   ├── template.html
│   ├── style.css          # Synthwave theme with neon glow effects
│   └── visualizer.js      # Chart rendering and interactivity
└── assets/
    └── movy-logo.png      # For the dashboard header

perf-results/              # Generated output directory
├── <timestamp-1>/         # Each run gets its own directory
│   ├── RenderSurface.toAnsi_<timestamp>.json
│   ├── RenderEngine.render_stable_<timestamp>.json
│   └── RenderEngine.render_stable_with_toAnsi_<timestamp>.json
├── <timestamp-2>/
│   └── ...
├── index.html             # Interactive dashboard
├── style.css              # Copied from web-assets
├── visualizer.js          # Copied from web-assets
└── movy-logo.png          # Copied from assets
```

Each test run creates a new timestamped directory (e.g., `2025-11-19T14-33-08`). This makes it easy to compare runs over time or after code changes.

## Understanding the Dashboard

The visualization dashboard is designed around a simple idea: show everything that matters, make it easy to explore, and access the raw data.

### Navigation

Click the hamburger menu (top-right) to jump between sections:
- **Overview** - High-level stats and test descriptions
- **Benchmark Runs** - Table of all test runs with system info
- **Performance Charts** - Interactive visualizations
- **Raw Data** - Direct links to JSON files

The menu slides in from the left and closes when you click anywhere outside it, press Escape, or select a section.

### Chart Types

The dashboard includes several chart types, each showing a different perspective on performance:

**Per-Test Charts:**
- Line charts showing throughput (megapixels/sec) vs size
- Bar charts showing time per iteration
- Scatter plots revealing scaling behavior

**Comparison Charts** (comparing all three test types at 64x64):

1. **Simple Bar Chart** - Direct throughput comparison
   - Shows which test is fastest at a glance
   - Typically render_stable is 5-10x faster than the combined pipeline

2. **Grouped Bar Chart** - Multi-metric view with dual Y-axes
   - Left axis (cyan): Megapixels/sec and Speed Index
   - Right axis (magenta): Iterations/sec
   - Shows both throughput and latency characteristics
   - Dual axes solve the scale problem (iterations/sec is ~1000x larger than other metrics)

3. **Radar Chart** - Performance profile across 5 dimensions
   - Normalized metrics show relative strengths
   - Easy to see which test excels where
   - Good for presentations and high-level comparisons

### Interpreting Metrics

**Megapixels/sec (MP/sec)** - Higher is better
- Measures throughput: how many pixels processed per second
- Useful for comparing different implementations
- Scales with sprite/output size

**Iterations/sec** - Higher is better
- How many complete test iterations completed per second
- Better for comparing efficiency across different sizes
- More stable metric for micro-benchmarks

**Time per iteration (μs)** - Lower is better
- Latency metric: how long each iteration takes
- More intuitive for understanding frame budgets
- "Can I hit 60 FPS?" → Need < 16,667 μs per frame

**Speed Index** - Higher is better
- Computed as `(1 / time_per_iter_us) × 1000`
- Inverse of latency, normalized for visibility in charts
- Matches the intuition that "faster = higher"

## Advanced Usage

### Running Specific Tests

```bash
# Only test ANSI conversion
zig build perf-runner -- -tests "toAnsi"

# Test rendering only (skip ANSI conversion)
zig build perf-runner -- -tests "render_stable"

# Run multiple tests
zig build perf-runner -- -tests "toAnsi,render_stable"
```

### Custom Iteration Count

The default 100,000 iterations is thorough but might be slow on your system. Reduce it for quick checks:

```bash
# Fast run for development (still statistically valid)
zig build perf-runner -- -iterations 10000

# Very quick sanity check
zig build perf-runner -- -iterations 1000
```

Higher iteration counts give more stable numbers but take longer. 10,000 is usually enough for development work.

### Regenerating Visualizations

Made changes to the dashboard CSS or JavaScript? Regenerate the HTML without rerunning tests:

```bash
zig build perf-html-gen
```

This scans `perf-results/` for all test runs and rebuilds `index.html` with the updated styling and charts. Useful when tweaking the visualization or adding new chart types.

You can also run the generator directly with a custom directory:

```bash
./zig-out/bin/perf-html-gen my-custom-results
```

### Custom Output Directory

```bash
zig build perf-runner -- -output_dir my-results
```

Results will go to `my-results/<timestamp>/` instead of the default `perf-results/`.

## Technical Notes

### JSON Output Format

Each test produces a JSON file with this structure:

```json
{
  "test_name": "RenderSurface.toAnsi",
  "timestamp": "2025-11-19T14-33-08",
  "system_info": {
    "cpu_model": "aarch64 (apple_m4)",
    "cpu_cores": 10,
    "os": "macos",
    "zig_version": "0.15.2",
    "build_mode": "ReleaseFast"
  },
  "results": [
    {
      "name": "64x64",
      "width": 64,
      "height": 64,
      "pixels": 4096,
      "iterations": 100000,
      "elapsed_ns": 5869437000,
      "time_per_iter_us": 58.69,
      "iter_per_sec": 17039.91,
      "megapixels_per_sec": 69.79
    }
  ]
}
```

All timing fields use high-precision measurements. The `elapsed_ns` field is the raw nanosecond count from `std.time.nanoTimestamp()`. Derived metrics are calculated to avoid rounding errors.

### Build Integration

The performance suite is fully integrated with the main MOVY build system:

- `perf-runner` - Runs tests and generates HTML
- `perf-html-gen` - Regenerates HTML only
- Individual test executables (for debugging):
  - `perf-RenderSurface.toAnsi`
  - `perf-RenderEngine.render_stable`
  - `perf-RenderEngine.render_stable_with_toAnsi`

All executables are built to `zig-out/bin/` and use `ReleaseFast` optimization.

### Adding New Tests

To add a new performance test:

1. Create a new test file in `perf-tst/tests/your_test.zig`
2. Implement the test structure (see existing tests as examples)
3. Add the test to `runner.zig` in the `available_tests` array
4. Update `build.zig` to build your test executable
5. Results will automatically appear in the dashboard

The visualization system is data-driven. As long as your test outputs the standard JSON format, charts will be generated automatically.

### Extending Visualizations

The dashboard uses Chart.js for rendering. To add new chart types:

1. Edit `web-assets/visualizer.js`
2. Add your chart rendering function
3. Call it from the appropriate section (e.g., `renderCharts()`)
4. Regenerate with `zig build perf-html-gen`

The embedded JSON data is available in JavaScript as `embeddedData[runKey]`, where each runKey is formatted as `"YYYY-MM-DD/HH-MM-SS"`. No need to deal with fetch() or CORS-everything's embedded directly in the HTML.

## Why These Specific Tests?

I picked these tests to answer specific questions:

**RenderSurface.toAnsi** → "How expensive is terminal output rendering?"
- ANSI conversion is pure overhead
- Can't be skipped in real usage
- Shows if we should cache ANSI strings or convert on-demand

**RenderEngine.render_stable** → "How fast is the core compositor?"
- No ANSI conversion noise in the measurements
- Tests z-ordering, alpha blending, pixel-level operations
- Different aspect ratios reveal cache and memory access patterns

**render_stable_with_toAnsi** → "What's the real-world performance?"
- Measures what actually happens in production
- Gap between this and sum of parts shows hidden overhead
- Helps identify optimization opportunities

## Interpreting Results

A few rules of thumb when looking at the data:

**Megapixels/sec increases with size?**
That's good. It means you're getting more efficient with larger sprites (better cache utilization, less per-pixel overhead).

**render_stable_with_toAnsi takes longer than render_stable + toAnsi separately?**
There's overhead in the combined pipeline.

**Big gap between 16:9 and square outputs?**
Memory layout matters. Might be worth profiling to see if certain sizes/strides perform better.

**Performance varies between runs?**
Make sure you're in ReleaseFast mode and nothing else is hogging the CPU. Also check if your test is too short (increase iterations).

## So ...

The visualization dashboard is self-contained HTML/CSS/JS with no build dependencies. If you want to customize it, just edit the files in `web-assets/` and regenerate. The code is commented and follows standard Chart.js patterns.

Happy benchmarking!

---

## v0.0.3 - Performance Optimizations & Z-Ordering Implementation

### Performance Improvements

#### RenderEngine Optimizations

All render functions in `RenderEngine` have been optimized with overdue performance improvements:

**Optimized Functions:**
- `render()` - Core surface compositing with z-index and clipping
- `renderOver()` - Surface compositing with overwrite behavior
- `renderSurfaceOver()` - Single surface rendering with overwrite
- `renderComposite()` - Aligned surface compositing

**Optimization Techniques Applied:**
1. **Hoisted invariant calculations** - Position offsets, dimension casts computed once per surface instead of per-pixel
2. **Pre-computed row offsets** - Row multiplication eliminated from inner loops (computed once per row instead of per-pixel)
3. **Early row rejection** - Entire rows skipped when out of bounds
4. **Reduced type conversions** - Integer casts moved outside hot loops

**Performance Impact:**
- Cleaner, more maintainable code
- Better compiler optimization opportunities
- Eliminates hundreds of redundant calculations per frame (if not hoisted by compiler)
- Modest performance gains (0.7-2% in stress tests, but more significant in complex scenes)

### Z-Index Ordering Implementation

**New/overdue Feature:** All render functions now properly respect surface z-index values for correct layering.

#### New `zSort()` Helper Function

An efficient z-ordering implementation optimized for typical use cases:

```zig
/// Sorts surface indices by Z value (highest Z first, back-to-front rendering)
/// Optimized: skips sort if all Z values are equal -> previous behaviour
/// Handles up to 2048 surfaces with stack allocation
fn zSort(surfaces: []const *RenderSurface, indices: []usize) void
```

**Key Features:**
- **Smart optimization:** Zero-cost when all Z values are equal (common single-layer case)
- **Stack allocation:** Uses 16 KB stack buffer for up to 2048 surfaces
- **Stable sort:** Preserves insertion order for surfaces with equal Z values
- **Graceful handling:** Silent truncation beyond 2048 surfaces (extremely rare edge case)
- **Back-to-front rendering:** Highest Z renders first (foreground), lowest Z renders last (background)

**Rendering Order:**
- **Before:** Surfaces rendered in array insertion order
- **After:** Surfaces rendered by Z value

**Performance Overhead:**
- ~2% when sorting needed (2-20 surfaces typical)
- 0% when all Z values equal (optimization skips sort)

### Render Performance Testing Infrastructure

#### New Stress Test

Added `examples/render_stress_test.zig`:
- 100,000 iteration render benchmark
- 200×100 pixel output surface
- 2 moving, overlapping sprites
- Reports: iterations/sec, time per iteration, megapixels/sec
- Run with: `zig build run-render_stress_test`

**Baseline Performance (Apple Silicon M4-series):**
- ~50,000 iterations/second
- ~19-20 µs per iteration
- ~1,000-1,040 megapixels/second
- 100k iterations in ~1.9-2.0 seconds

### Technical Details

#### Modified Files:
- `src/render/RenderEngine.zig` - All optimizations and z-ordering
- `examples/render_stress_test.zig` - New performance testing tool
- `build.zig` - Added stress test build target

#### API Compatibility:
- **No breaking changes** - All function signatures unchanged
- **Behavioral change:** Z-index now properly respected (surfaces with higher Z render first)
- **Performance:** Optimizations are transparent

#### Code Quality:
- Added comments explaining optimizations
- DRY principle: Single `zSort()` function reused across all render methods
- Improved code readability with clearer variable names
- Better documentation of rendering order

---

### Impact on Applications

**Before these changes:**
- Surface layering was depended on insertion order
- Wasted CPU cycles on redundant calculations

**After these changes:**
- **Proper z-ordering:** Set `surface.z` to control layering (higher Z = foreground)
- **Better performance:** Cleaner code enables better compiler optimizations

**Migration Notes:**
- If you were relying on insertion order for layering, you may need to set explicit Z values
- Default Z value is 0 - surfaces with same Z maintain insertion order (stable sort)
- For most applications, no changes required

