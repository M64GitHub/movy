//! Claude Mouse Demo - a toy that tests the mouse.
//!
//! Claude is the spark. It follows the pointer and invites you to try what a
//! mouse can do: click, draw, turn the wheel, and all of that with SHIFT, ALT
//! and CTRL. The board on the right lights a lamp for everything that really
//! arrived, so what stays dark is what your terminal keeps for itself. The
//! last line shows the newest report as the terminal sent it, and as
//! movy.input understood it.
//!
//!   zig build run-claude-mouse-demo                   -> play (ESC / q quits)
//!   zig build run-claude-mouse-demo -- shot 12 a.png  -> headless: a small bot
//!       plays along for 12 seconds, then the picture is saved
//!   zig build run-claude-mouse-demo -- export dir     -> the whole tour as PNG
//!       frames, for tools/makevideo.sh
//!
//! Made with movy.Frame (light), movy.GlyphLayer (text in the scene),
//! movy.DiffOutput (terminal output) and movy.VideoExport (pictures).

const std = @import("std");
const movy = @import("movy");

const V3 = movy.color.V3;
const v3 = movy.color.v3;
const Mouse = movy.input.Mouse;

const FPS = 60;
const DT: f32 = 1.0 / @as(f32, FPS);
const FRAME_NS: i128 = 1_000_000_000 / FPS;

// The demo fills the terminal, within these limits.
const MIN_COLS = 80;
const MIN_ROWS = 24;
const MAX_COLS = 160;
const MAX_ROWS = 50;

fn float(v: anytype) f32 {
    return @floatFromInt(v);
}

fn round(v: f32) i32 {
    return @intFromFloat(@round(std.math.clamp(v, -9999, 9999)));
}

const V2 = struct {
    x: f32 = 0,
    y: f32 = 0,

    fn add(a: V2, b: V2) V2 {
        return .{ .x = a.x + b.x, .y = a.y + b.y };
    }
    fn sub(a: V2, b: V2) V2 {
        return .{ .x = a.x - b.x, .y = a.y - b.y };
    }
    fn scale(a: V2, s: f32) V2 {
        return .{ .x = a.x * s, .y = a.y * s };
    }
    fn lerp(a: V2, b: V2, t: f32) V2 {
        return a.add(b.sub(a).scale(t));
    }
    fn len(a: V2) f32 {
        return @sqrt(a.x * a.x + a.y * a.y);
    }
    fn polar(angle: f32, r: f32) V2 {
        return .{ .x = @cos(angle) * r, .y = @sin(angle) * r };
    }
};

// ------------------------------------------------------------------ colors

const Theme = struct {
    name: []const u8,
    sky: V3, // background, top
    ground: V3, // and bottom
    dot: V3, // the lattice
    spark: V3, // Claude
    eye: V3,
    text: V3,
    dim: V3,
    left: V3, // each button has a color, in the scene and on the board
    middle: V3,
    right: V3,
    wheel: V3,

    /// Every color a step closer to those of `to`.
    fn toward(from: Theme, to: Theme, t: f32) Theme {
        var mixed = to;
        inline for (std.meta.fields(Theme)) |field| {
            if (field.type == V3) @field(mixed, field.name) =
                @field(from, field.name).lerp(@field(to, field.name), t);
        }
        return mixed;
    }

    fn button(self: Theme, b: u8) V3 {
        return switch (b) {
            0 => self.left,
            1 => self.middle,
            else => self.right,
        };
    }
};

const THEMES = [_]Theme{
    .{
        .name = "ember",
        .sky = v3(0.030, 0.022, 0.060),
        .ground = v3(0.085, 0.035, 0.055),
        .dot = v3(0.26, 0.17, 0.20),
        .spark = v3(0.85, 0.44, 0.30),
        .eye = v3(0.12, 0.05, 0.05),
        .text = v3(1.00, 0.93, 0.86),
        .dim = v3(0.60, 0.50, 0.52),
        .left = v3(1.00, 0.52, 0.22),
        .middle = v3(0.15, 0.85, 0.75),
        .right = v3(0.68, 0.45, 1.00),
        .wheel = v3(1.00, 0.82, 0.35),
    },
    .{
        .name = "C64",
        .sky = v3(0.20, 0.15, 0.46),
        .ground = v3(0.23, 0.18, 0.52),
        .dot = v3(0.40, 0.35, 0.70),
        .spark = v3(0.78, 0.82, 0.48),
        .eye = v3(0.16, 0.12, 0.40),
        .text = v3(0.74, 0.70, 1.00),
        .dim = v3(0.56, 0.51, 0.86),
        .left = v3(0.95, 0.60, 0.50),
        .middle = v3(0.48, 0.80, 0.86),
        .right = v3(0.62, 0.90, 0.54),
        .wheel = v3(0.80, 0.84, 0.48),
    },
    .{
        .name = "Game Boy",
        .sky = v3(0.030, 0.100, 0.035),
        .ground = v3(0.050, 0.170, 0.050),
        .dot = v3(0.14, 0.32, 0.14),
        .spark = v3(0.61, 0.74, 0.06),
        .eye = v3(0.05, 0.17, 0.05),
        .text = v3(0.76, 0.88, 0.24),
        .dim = v3(0.38, 0.56, 0.16),
        .left = v3(0.72, 0.86, 0.12),
        .middle = v3(0.45, 0.72, 0.20),
        .right = v3(0.30, 0.60, 0.25),
        .wheel = v3(0.80, 0.92, 0.35),
    },
};

/// SHIFT, ALT, CTRL: the same in every theme, so they can be told apart.
const MOD_COLORS = [3]V3{
    v3(0.55, 0.95, 0.35),
    v3(0.25, 0.75, 1.00),
    v3(1.00, 0.40, 0.65),
};
const MOD_NAMES = [3][]const u8{ "SHIFT", "ALT", "CTRL" };

// --------------------------------------------------------------- the board

const Row = enum(usize) {
    move,
    click_left,
    click_middle,
    click_right,
    draw_left,
    draw_middle,
    draw_right,
    wheel_up,
    wheel_down,
    wheel_left,
    wheel_right,

    const names = [_][]const u8{
        "move",       "left click",  "middle click", "right click",
        "left drag",  "middle drag", "right drag",   "wheel up",
        "wheel down", "wheel left",  "wheel right",
    };

    fn click(b: u8) Row {
        return @enumFromInt(@intFromEnum(Row.click_left) + b);
    }
    fn draw(b: u8) Row {
        return @enumFromInt(@intFromEnum(Row.draw_left) + b);
    }
    fn color(self: Row, theme: Theme) V3 {
        return switch (self) {
            .move => theme.text,
            .click_left, .draw_left => theme.left,
            .click_middle, .draw_middle => theme.middle,
            .click_right, .draw_right => theme.right,
            else => theme.wheel,
        };
    }
};
const ROWS = Row.names.len;

/// The columns of the board: without a key, then with SHIFT, ALT, CTRL.
const COLS = 4;
const Keys = [COLS]bool;
const SHIFT = 1;
const ALT = 2;
const CTRL = 3;

const BOARD_W = 36;
const BOARD_LAMPS = 15; // first lamp column
const BOARD_Y = 1; // its header; the lamps start two rows below
const BOARD_H = ROWS + 5;

const Lamp = struct {
    state: enum { dark, pressed, lit } = .dark,
    heat: f32 = 0, // 1 when a report comes in, then cools down
};

// ---------------------------------------------------------- the invitation

const Invitation = struct { say: []const u8, praise: []const u8 };

const TOUR = [_]Invitation{
    .{
        .say = "Hi, I am Claude! Move the mouse, I will follow you.",
        .praise = "There you are!",
    },
    .{
        .say = "Now click. Every button has a color of its own.",
        .praise = "Oh, warm!",
    },
    .{
        .say = "And the right button?",
        .praise = "Pretty, isn't it?",
    },
    .{
        .say = "Hold a button and draw something. Light stays for a while.",
        .praise = "An artist!",
    },
    .{
        .say = "Turn the wheel, up and down. I grow and I shrink.",
        .praise = "Just the right size.",
    },
    .{
        .say = "Scroll sideways to spin me. Two fingers on a trackpad do it.",
        .praise = "Wheeeee!",
    },
    .{
        .say = "Hold CTRL and click: that plants a star. Plant a few!",
        .praise = "Our own constellation.",
    },
    .{
        .say = "Hold ALT and click. Careful, big waves.",
        .praise = "Splash!",
    },
    .{
        .say = "SHIFT and the wheel: how about other colors?",
        .praise = "I like this one.",
    },
    .{
        .say = "One more: hold CTRL and draw.",
        .praise = "Four times as good!",
    },
    .{
        .say = "That was the tour. Thank you for playing with me!",
        .praise = "",
    },
};
const LAST = TOUR.len - 1;
const PRAISE_TIME: f32 = 1.6;
const TYPE_SPEED: f32 = 42; // characters per second

// --------------------------------------------------------- things that move

/// A fixed number of T. A new one takes the place of the oldest.
fn Ring(comptime T: type, comptime size: usize) type {
    return struct {
        items: [size]T = @splat(.{}),
        next: usize = 0,

        fn add(self: *@This(), item: T) void {
            self.items[self.next] = item;
            self.next = (self.next + 1) % size;
        }
    };
}

const Particle = struct {
    at: V2 = .{},
    speed: V2 = .{},
    life: f32 = 0, // 1 -> 0
    fade: f32 = 1, // how much of it per second
    color: V3 = .{},
};

const Wave = struct {
    at: V2 = .{},
    r: f32 = 0,
    speed: f32 = 0,
    power: f32 = 0,
    color: V3 = .{},
};

/// Carries the light from the pointer to a lamp that was never lit before.
const Courier = struct {
    from: V2 = .{},
    to: V2 = .{},
    t: f32 = 1, // 0 -> 1
    row: usize = 0,
    col: usize = 0,
};

const Star = struct { at: V2 = .{}, age: f32 = 0, color: V3 = .{} };

// ---------------------------------------------------------------- the demo

const Demo = struct {
    allocator: std.mem.Allocator,
    frame: *movy.Frame,
    glyphs: *movy.GlyphLayer,
    paint: []V3, // what was drawn with the mouse; fades slowly
    cols: i32,
    rows: i32,
    size: V2, // in pixels

    t: f32 = 0,
    prng: std.Random.DefaultPrng = .init(64),
    theme: Theme = THEMES[0],
    theme_goal: usize = 0,
    theme_wait: f32 = 0,

    // the mouse
    pointer: V2,
    reports: u32 = 0,
    last: struct { buf: [64]u8 = undefined, len: usize = 0, mouse: ?Mouse = null } = .{},
    mods: [3]f32 = @splat(0), // how much of the SHIFT, ALT, CTRL satellite shows
    pressed: [3]Keys = @splat(@splat(false)), // the keys held at each press

    // Claude
    at: V2,
    speed: V2 = .{},
    radius: f32 = 9,
    radius_goal: f32 = 9,
    angle: f32 = 0,
    spin: f32 = 0,
    joy: f32 = 0,

    // the pen
    pen_on: bool = false,
    pen: V2 = .{},
    pen_goal: V2 = .{},
    pen_button: u8 = 0,
    pen_mirror: bool = false,

    particles: Ring(Particle, 400) = .{},
    waves: Ring(Wave, 16) = .{},
    couriers: Ring(Courier, 16) = .{},
    stars: [16]Star = undefined,
    star_count: usize = 0,
    lamps: [ROWS][COLS]Lamp = @splat(@splat(.{})),

    // the tour
    step: usize = 0,
    step_age: f32 = 0,
    praise: f32 = 0, // seconds left

    fn init(allocator: std.mem.Allocator, cols: usize, rows: usize) !*Demo {
        const frame = try movy.Frame.init(
            allocator,
            @intCast(cols),
            @intCast(rows * 2),
        );
        errdefer frame.deinit();
        frame.glow_decay = 0.80;
        frame.scanline_mul = 0.92;
        frame.setVignette(0.35);

        const glyphs = try movy.GlyphLayer.init(allocator, cols, rows);
        errdefer glyphs.deinit();
        try frame.setGlyphs(glyphs);

        const paint = try allocator.alloc(V3, cols * rows * 2);
        errdefer allocator.free(paint);
        @memset(paint, .{});

        const size: V2 = .{ .x = float(cols), .y = float(rows * 2) };
        const middle: V2 = .{ .x = size.x * 0.32, .y = size.y * 0.5 };
        const self = try allocator.create(Demo);
        self.* = .{
            .allocator = allocator,
            .frame = frame,
            .glyphs = glyphs,
            .paint = paint,
            .cols = @intCast(cols),
            .rows = @intCast(rows),
            .size = size,
            .pointer = middle,
            .at = middle,
        };
        return self;
    }

    fn deinit(self: *Demo) void {
        const allocator = self.allocator;
        self.frame.deinit();
        self.glyphs.deinit();
        allocator.free(self.paint);
        allocator.destroy(self);
    }

    fn random(self: *Demo, from: f32, to: f32) f32 {
        return from + self.prng.random().float(f32) * (to - from);
    }

    /// Back to the start: dark lamps, empty sky.
    fn clear(self: *Demo) void {
        self.lamps = @splat(@splat(.{}));
        self.star_count = 0;
        self.step = 0;
        self.step_age = 0;
        self.praise = 0;
        // let the picture go up in sparks
        for (self.paint, 0..) |*p, i| {
            if (p.r + p.g + p.b > 0.5 and i % 7 == 0) {
                const w: usize = @intCast(self.cols);
                self.particles.add(.{
                    .at = .{ .x = float(i % w), .y = float(i / w) },
                    .speed = .{ .x = self.random(-9, 9), .y = self.random(-30, -5) },
                    .life = 1,
                    .color = p.*,
                });
            }
            p.* = .{};
        }
    }

    // ---------------------------------------------------- a report comes in

    /// `m` in cells of the demo's own area.
    fn onMouse(self: *Demo, m: Mouse) void {
        self.reports += 1;
        self.remember(m);

        // A cell is one pixel wide and two high: take its middle.
        self.pointer = .{ .x = float(m.x), .y = float(m.y) * 2 + 0.5 };
        for (&self.mods, [3]bool{ m.shift, m.alt, m.ctrl }) |*shown, held|
            shown.* = if (held) 1 else @min(shown.*, 0.3);

        const keys: Keys = .{
            !m.shift and !m.alt and !m.ctrl, m.shift, m.alt, m.ctrl,
        };
        const button = @min(m.button, 2);

        switch (m.event) {
            .Down => {
                self.light(Row.click(button), keys, .pressed);
                self.pressed[button] = keys;
                self.onPress(button, m);
            },
            .Up => {
                // the lamps of the press, also if the key was let go earlier
                self.light(Row.click(button), self.pressed[button], .lit);
                self.pressed[button] = @splat(false);
                self.penUp();
                self.wave(28, 0.35, self.theme.button(button));
            },
            .WheelUp, .WheelDown => {
                const up = m.event == .WheelUp;
                self.light(if (up) .wheel_up else .wheel_down, keys, .lit);
                if (m.shift)
                    self.nextTheme(up)
                else
                    self.grow(if (up) 1 else -1);
            },
            // the order matters: a sideways wheel is a .Move too
            .Move => if (m.wheel_x != 0) {
                const right = m.wheel_x > 0;
                self.light(if (right) .wheel_right else .wheel_left, keys, .lit);
                // macOS turns SHIFT + wheel into a sideways wheel
                if (m.shift)
                    self.nextTheme(right)
                else
                    self.spin = std.math.clamp(
                        self.spin + float(m.wheel_x) * 1.1,
                        -16,
                        16,
                    );
            } else if (m.drag) {
                self.light(Row.draw(button), keys, .lit);
                self.penMove(button, m);
            } else {
                self.light(.move, keys, .lit);
                // no button any more: a release we never heard of
                self.penUp();
            },
        }
    }

    /// Keeps the report for the last line. Its bytes do not live long.
    fn remember(self: *Demo, m: Mouse) void {
        const raw = m.sequence[@min(1, m.sequence.len)..];
        const n = @min(raw.len, self.last.buf.len);
        @memcpy(self.last.buf[0..n], raw[0..n]);
        self.last.len = n;
        self.last.mouse = m;
    }

    fn light(
        self: *Demo,
        row: Row,
        keys: Keys,
        state: @FieldType(Lamp, "state"),
    ) void {
        const r = @intFromEnum(row);
        for (keys, 0..) |held, col| {
            if (!held) continue;
            const lamp = &self.lamps[r][col];
            if (lamp.state == .dark) self.couriers.add(.{
                .from = self.pointer,
                .to = self.lampAt(r, col),
                .t = 0,
                .row = r,
                .col = col,
            });
            if (@intFromEnum(state) > @intFromEnum(lamp.state)) lamp.state = state;
            lamp.heat = 1;
        }
    }

    fn lampAt(self: *const Demo, row: usize, col: usize) V2 {
        return .{
            .x = float(self.boardX() + BOARD_LAMPS + @as(i32, @intCast(col)) * 6),
            .y = float((BOARD_Y + 2 + row) * 2) + 0.5,
        };
    }

    fn boardX(self: *const Demo) i32 {
        return self.cols - BOARD_W - 2;
    }

    fn onPress(self: *Demo, button: u8, m: Mouse) void {
        const color = self.theme.button(button);
        if (m.ctrl) self.plantStar(color);
        if (m.alt) {
            self.frame.flash = 0.22;
            self.frame.flash_col = color;
            for ([_]f32{ 75, 55, 38 }) |speed| self.wave(speed, 1.6, color);
        }
        self.wave(44, 0.9, color);
        self.burst(self.pointer, 26, 46, color);
        self.penDown(button);
    }

    fn wave(self: *Demo, speed: f32, power: f32, color: V3) void {
        self.waves.add(.{
            .at = self.pointer,
            .speed = speed,
            .power = power,
            .color = color,
        });
    }

    fn burst(self: *Demo, at: V2, count: usize, speed: f32, color: V3) void {
        for (0..count) |_| self.particles.add(.{
            .at = at,
            .speed = .polar(
                self.random(0, std.math.tau),
                speed * self.random(0.25, 1.0),
            ),
            .life = 1,
            .fade = self.random(0.9, 2.2),
            .color = color.lerp(v3(1, 1, 1), self.random(0, 0.35)),
        });
    }

    fn plantStar(self: *Demo, color: V3) void {
        if (self.star_count == self.stars.len) {
            std.mem.copyForwards(Star, self.stars[0..], self.stars[1..]);
            self.star_count -= 1;
        }
        self.stars[self.star_count] = .{ .at = self.pointer, .color = color };
        self.star_count += 1;
    }

    fn grow(self: *Demo, by: f32) void {
        self.radius_goal = std.math.clamp(self.radius_goal + by, 5, 20);
    }

    /// A wheel sends many steps, a trackpad even more: one theme at a time.
    fn nextTheme(self: *Demo, forward: bool) void {
        if (self.theme_wait > 0) return;
        self.theme_wait = 0.45;
        const by = if (forward) 1 else THEMES.len - 1;
        self.theme_goal = (self.theme_goal + by) % THEMES.len;
    }

    // ------------------------------------------------------------- drawing
    // The pen glides after the pointer, for a smooth line. Every report
    // leaves a bright point at its own place: that shows how many there are.

    fn penDown(self: *Demo, button: u8) void {
        self.pen_on = true;
        self.pen = self.pointer;
        self.pen_goal = self.pointer;
        self.pen_button = button;
        self.pen_mirror = false;
    }

    fn penMove(self: *Demo, button: u8, m: Mouse) void {
        if (!self.pen_on or self.pen_button != button) self.penDown(button);
        self.pen_goal = self.pointer;
        self.pen_mirror = m.ctrl;
        const white = self.theme.button(button).lerp(v3(1, 1, 1), 0.6);
        self.dab(self.pointer, 0.5, white);
        if (m.alt) self.burst(self.pointer, 3, 18, white);
    }

    fn penUp(self: *Demo) void {
        if (!self.pen_on) return;
        self.line(self.pen, self.pen_goal);
        self.pen_on = false;
    }

    fn line(self: *Demo, from: V2, to: V2) void {
        const way = to.sub(from).len();
        if (way < 0.05) return;
        // on the way, orange turns red, violet pink and teal blue
        const pure = self.theme.button(self.pen_button);
        const turned = pure.mul(v3(1.2, 0.55, 1.25));
        const color = pure.lerp(turned, 0.5 + 0.5 * @sin(self.t * 3));
        const steps: usize = @intFromFloat(@ceil(way / 0.6));
        for (1..steps + 1) |i|
            self.dab(from.lerp(to, float(i) / float(steps)), 1.0, color);
    }

    fn dab(self: *Demo, at: V2, r: f32, color: V3) void {
        self.dabOne(at, r, color);
        if (!self.pen_mirror) return;
        const right = self.size.x - 1 - at.x;
        const below = self.size.y - 1 - at.y;
        self.dabOne(.{ .x = right, .y = at.y }, r, color);
        self.dabOne(.{ .x = at.x, .y = below }, r, color);
        self.dabOne(.{ .x = right, .y = below }, r, color);
    }

    fn dabOne(self: *Demo, at: V2, r: f32, color: V3) void {
        const cx = round(at.x);
        const cy = round(at.y);
        var y = cy - 2;
        while (y <= cy + 2) : (y += 1) {
            var x = cx - 2;
            while (x <= cx + 2) : (x += 1) {
                if (!self.frame.inBounds(x, y)) continue;
                const d = at.sub(.{ .x = float(x), .y = float(y) }).len();
                const c = color.scale(std.math.clamp(r + 0.5 - d, 0, 1));
                const p = &self.paint[self.frame.idx(x, y)];
                p.* = .{
                    .r = @max(p.r, c.r),
                    .g = @max(p.g, c.g),
                    .b = @max(p.b, c.b),
                };
            }
        }
    }

    // ------------------------------------------------------------ the tour

    fn has(self: *const Demo, row: Row, col: ?usize) bool {
        const lamps = self.lamps[@intFromEnum(row)];
        if (col) |c| return lamps[c].state != .dark;
        for (lamps) |lamp| if (lamp.state != .dark) return true;
        return false;
    }

    /// True if what the tour asks for at `step` has arrived.
    fn arrived(self: *const Demo, step: usize) bool {
        return switch (step) {
            0 => self.reports > 0,
            1 => self.has(.click_left, null),
            2 => self.has(.click_right, null),
            3 => self.has(.draw_left, null) or self.has(.draw_middle, null) or
                self.has(.draw_right, null),
            4 => self.has(.wheel_up, null) and self.has(.wheel_down, null),
            5 => self.has(.wheel_left, null) or self.has(.wheel_right, null),
            6 => self.has(.click_left, CTRL) or self.has(.click_middle, CTRL) or
                self.has(.click_right, CTRL),
            7 => self.has(.click_left, ALT) or self.has(.click_middle, ALT) or
                self.has(.click_right, ALT),
            8 => self.has(.wheel_up, SHIFT) or self.has(.wheel_down, SHIFT) or
                self.has(.wheel_left, SHIFT) or self.has(.wheel_right, SHIFT),
            9 => self.has(.draw_left, CTRL) or self.has(.draw_middle, CTRL) or
                self.has(.draw_right, CTRL),
            else => false,
        };
    }

    fn nextStep(self: *Demo) void {
        if (self.step == LAST) return;
        self.step += 1;
        // no need to ask for what was there already
        while (self.step < LAST and self.arrived(self.step)) self.step += 1;
        self.step_age = 0;
        self.praise = 0;
    }

    fn guide(self: *Demo) void {
        self.step_age += DT;
        if (self.praise > 0) {
            self.praise -= DT;
            if (self.praise <= 0) self.nextStep();
        } else if (self.arrived(self.step)) {
            // everybody gets to read the greeting
            const least: f32 = if (self.step == 0) 3.0 else 0.2;
            if (self.step_age < least) return;
            self.praise = PRAISE_TIME;
            self.step_age = 0;
            self.joy = 1;
        }

        // fireworks at the end
        if (self.step == LAST and self.step_age < 5 and self.random(0, 1) < 0.07) {
            const at: V2 = .{
                .x = self.random(0.06, 0.94) * float(self.boardX()),
                .y = self.random(0.1, 0.8) * self.size.y,
            };
            const color = self.theme.button(@intFromFloat(self.random(0, 2.99)));
            self.burst(at, 30, 50, color);
            self.waves.add(.{ .at = at, .speed = 40, .power = 0.8, .color = color });
            self.joy = 1;
        }
    }

    // ------------------------------------------------------- one frame, 1/60

    fn update(self: *Demo) void {
        self.t += DT;
        self.guide();
        self.follow();

        self.theme_wait -= DT;
        self.theme = self.theme.toward(THEMES[self.theme_goal], 0.10);
        self.frame.flash *= 0.86;
        for (&self.mods) |*shown| shown.* = @max(0, shown.* - DT * 0.7);
        for (&self.lamps) |*row| for (row) |*lamp| {
            lamp.heat = @max(0, lamp.heat - DT * 1.6);
        };

        if (self.pen_on) {
            const next = self.pen.lerp(self.pen_goal, 0.45);
            self.line(self.pen, next);
            self.pen = next;
        }
        for (self.paint) |*p| {
            p.* = if (p.r + p.g + p.b > 0.02) p.scale(0.9975) else .{};
        }

        for (&self.particles.items) |*p| {
            if (p.life <= 0) continue;
            p.life -= DT * p.fade;
            p.at = p.at.add(p.speed.scale(DT));
            p.speed = p.speed.scale(0.965);
            p.speed.y += 14 * DT;
        }
        for (&self.waves.items) |*w| {
            w.r += w.speed * DT;
            w.power *= 0.975;
        }
        for (self.stars[0..self.star_count]) |*star| star.age += DT;
        for (&self.couriers.items) |*c| {
            if (c.t >= 1) continue;
            c.t += DT * 1.5;
            if (c.t < 1) continue;
            self.lamps[c.row][c.col].heat = 1;
            const row: Row = @enumFromInt(c.row);
            self.burst(c.to, 8, 16, row.color(self.theme));
        }
    }

    /// Claude stays beside the pointer, not on top of it.
    fn follow(self: *Demo) void {
        self.radius += (self.radius_goal - self.radius) * 0.12;
        self.joy = @max(0, self.joy - DT * 0.8);

        var goal = self.pointer;
        if (self.reports == 0) {
            goal = goal.add(.{
                .x = @sin(self.t * 0.9) * 8,
                .y = @sin(self.t * 1.7) * 4,
            });
        } else {
            const away = self.at.sub(self.pointer);
            const d = @max(away.len(), 0.01);
            goal = goal.add(away.scale((self.radius + 7) / d));
        }
        goal = self.besideTheText(goal);
        // a spring, a little too soft to stop at once
        self.speed = self.speed.add(goal.sub(self.at).scale(38 * DT));
        self.speed = self.speed.scale(0.88);
        self.at = self.at.add(self.speed.scale(DT * 6));

        self.angle += (self.spin + 0.25 + self.joy * 4) * DT;
        self.spin *= 0.985;
        if (@abs(self.spin) > 3) {
            const a = self.random(0, std.math.tau);
            const turn: f32 = if (self.spin > 0) 1.3 else -1.3;
            self.particles.add(.{
                .at = self.at.add(.polar(a, self.radius)),
                .speed = .polar(a + turn, @abs(self.spin) * 4),
                .life = 0.8,
                .fade = 1.6,
                .color = self.theme.wheel,
            });
        }
    }

    /// The nearest place that leaves the board and the words readable.
    fn besideTheText(self: *const Demo, goal: V2) V2 {
        const room = self.radius + 2;
        var at: V2 = .{
            .x = std.math.clamp(goal.x, room, self.size.x - room),
            .y = std.math.clamp(goal.y, room, self.size.y - 8 - room),
        };
        const left = float(self.boardX() - 2) - room;
        const below = float(BOARD_H * 2) + room;
        if (at.x <= left or at.y >= below) return at;
        const fits = below < self.size.y - 8 - room;
        if (fits and below - at.y < at.x - left) at.y = below else at.x = left;
        return at;
    }

    fn render(self: *Demo) void {
        const f = self.frame;
        f.beginFrame();
        self.glyphs.clear();
        self.drawBackground();
        self.drawStars();
        self.drawLattice();
        self.drawBoard();
        self.drawTitle();
        self.drawParticles();
        self.drawSpark();
        self.drawPointer();
        self.drawSpeech();
        self.drawLastReport(@intCast(self.rows - 1));
        f.glyphGlow(0.012);
        f.composite();
    }

    fn drawBackground(self: *Demo) void {
        const f = self.frame;
        const w: usize = @intCast(f.w);
        for (0..@intCast(f.h)) |y| {
            const row = self.theme.sky.lerp(
                self.theme.ground,
                float(y) / self.size.y,
            );
            for (y * w..(y + 1) * w) |i| {
                const p = self.paint[i];
                f.solid[i] = row.add(p);
                f.glow[i] = f.glow[i].add(p.scale(0.035));
            }
        }
    }

    /// A lattice of points that waves run through. They push it aside.
    fn drawLattice(self: *Demo) void {
        const f = self.frame;
        // counted from below, so that the speech runs between two lines
        var y: i32 = @mod(f.h - 2, 4);
        while (y < f.h) : (y += 4) {
            var x: i32 = 2;
            while (x < f.w) : (x += 4) {
                if (y < 8 and x < 36) continue; // the title
                if (y < BOARD_H * 2 and x >= self.boardX() - 2) continue;
                const at: V2 = .{ .x = float(x), .y = float(y) };
                var push: V2 = .{};
                var color = self.theme.dot;

                const near = 1 - at.sub(self.at).len() / (self.radius + 20);
                if (near > 0)
                    color = color.add(self.theme.spark.scale(near * near * 0.7));

                for (self.waves.items) |w| {
                    if (w.power < 0.03) continue;
                    const way = at.sub(w.at);
                    const d = way.len();
                    const k = 1 - @abs(d - w.r) / 7;
                    if (k <= 0 or d < 0.5) continue;
                    push = push.add(way.scale(k * w.power * 2.2 / d));
                    color = color.add(w.color.scale(k * k * w.power));
                }
                const px = round(at.x + push.x);
                const py = round(at.y + push.y);
                if (!f.inBounds(px, py)) continue;
                const i = f.idx(px, py);
                f.solid[i] = f.solid[i].add(color);
                f.gpx(px, py, color.scale(0.06));
            }
        }
    }

    fn drawStars(self: *Demo) void {
        const f = self.frame;
        const stars = self.stars[0..self.star_count];
        for (stars, 0..) |star, n| {
            // a dotted line from the star before, drawn once it is there
            if (n > 0) {
                const from = stars[n - 1].at;
                const way = star.at.sub(from);
                const shown = @min(1, star.age * 2);
                const count: usize = @intFromFloat(way.len() / 2);
                for (0..count) |i| {
                    const k = float(i) / float(count);
                    if (k > shown) break;
                    const at = from.add(way.scale(k));
                    const color = stars[n - 1].color.lerp(star.color, k);
                    f.px(round(at.x), round(at.y), color.scale(0.55));
                }
            }
            const x = round(star.at.x);
            const y = round(star.at.y);
            const born = @max(0, 1 - star.age * 1.5);
            const twinkle = 0.55 + 0.25 * @sin(self.t * 3 + float(n) * 2.1) + born;
            const white = star.color.lerp(v3(1, 1, 1), 0.7);
            f.px(x, y, white);
            f.gpx(x, y, star.color.scale(twinkle));
            for ([_][2]i32{ .{ 1, 0 }, .{ -1, 0 }, .{ 0, 1 }, .{ 0, -1 } }) |d| {
                f.px(x + d[0], y + d[1], star.color.scale(0.5 + 0.5 * twinkle));
                f.gpx(x + 2 * d[0], y + 2 * d[1], star.color.scale(0.4 * twinkle));
            }
        }
    }

    fn drawParticles(self: *Demo) void {
        const f = self.frame;
        for (self.particles.items) |p| {
            if (p.life <= 0) continue;
            f.gpx(round(p.at.x), round(p.at.y), p.color.scale(p.life * 0.9));
        }
        for (self.couriers.items) |c| {
            if (c.t >= 1) continue;
            const row: Row = @enumFromInt(c.row);
            const k = c.t * c.t * (3 - 2 * c.t);
            var at = c.from.lerp(c.to, k);
            at.y -= @sin(k * std.math.pi) * 9; // in a bow
            f.gpx(round(at.x), round(at.y), row.color(self.theme).scale(1.6));
        }
    }

    /// Claude: soft rays around a body with two eyes.
    fn drawSpark(self: *Demo) void {
        const f = self.frame;
        const rays = 11;
        const r = self.radius * (1 + 0.10 * @sin(self.joy * 20) * self.joy);
        const body = r * 0.46;

        var tips: [rays]V2 = undefined; // direction
        var lengths: [rays]f32 = undefined;
        for (&tips, &lengths, 0..) |*tip, *length, i| {
            const k = float(i);
            const a = self.angle + k * std.math.tau / rays +
                0.10 * @sin(k * 2.4);
            tip.* = .polar(a, 1);
            length.* = r * (0.86 + 0.14 * @sin(self.t * 2.2 + k * 1.9));
        }

        const reach = round(@ceil(r)) + 2;
        const cx = round(self.at.x);
        const cy = round(self.at.y);
        var y = cy - reach;
        while (y <= cy + reach) : (y += 1) {
            var x = cx - reach;
            while (x <= cx + reach) : (x += 1) {
                if (!f.inBounds(x, y)) continue;
                const p = (V2{ .x = float(x), .y = float(y) }).sub(self.at);
                const d = p.len();
                if (d > r + 2) continue;

                var cover = std.math.clamp(body + 0.5 - d, 0, 1);
                if (cover < 1) for (tips, lengths) |tip, length| {
                    const along = std.math.clamp(p.x * tip.x + p.y * tip.y, 0, length);
                    const off = p.sub(tip.scale(along)).len();
                    // thinner toward the tip
                    const half = r * (0.13 - 0.05 * along / length);
                    cover = @max(cover, std.math.clamp(half + 0.5 - off, 0, 1));
                };
                if (cover <= 0) continue;
                const warm = self.theme.spark.lerp(
                    self.theme.text,
                    0.28 * std.math.clamp(1 - d / r, 0, 1),
                );
                const i = f.idx(x, y);
                f.solid[i] = f.solid[i].lerp(warm, cover);
                f.glow[i] = f.glow[i].add(warm.scale(cover * 0.045));
                if (cover > 0.5) // in front of the title
                    self.glyphs.erase(@intCast(x), @intCast(@divTrunc(y, 2)));
            }
        }

        self.drawEyes(body);
        self.drawSatellites(r);
    }

    fn drawEyes(self: *Demo, body: f32) void {
        const look = self.pointer.sub(self.at);
        const far = @max(look.len(), 0.01);
        const shift = look.scale(body * 0.30 / far);
        const apart = @max(1, body * 0.42);
        const tall: i32 = if (body > 6) 3 else 2;
        // now and then they close for a moment
        const blink = @mod(self.t, 3.7) < 0.13;
        for ([_]f32{ -1, 1 }) |side| {
            const x = round(self.at.x + shift.x + side * apart);
            const y = round(self.at.y + shift.y - 0.5);
            const wide: i32 = if (body > 6) 2 else 1;
            if (blink)
                self.frame.rect(x, y + 1, wide, 1, self.theme.eye)
            else
                self.frame.rect(x, y, wide, tall, self.theme.eye);
        }
    }

    /// One for each key that is held: SHIFT, ALT, CTRL.
    fn drawSatellites(self: *Demo, r: f32) void {
        for (self.mods, MOD_COLORS, 0..) |shown, color, i| {
            if (shown <= 0.02) continue;
            const a = self.t * 3.2 + float(i) * std.math.tau / 3.0;
            const at = self.at.add(.polar(a, r + 5));
            const x = round(at.x);
            const y = round(at.y);
            const k = @min(1, shown * 1.5);
            self.frame.rect(x - 1, y - 1, 3, 3, color.scale(k));
            self.frame.px(x, y, v3(1, 1, 1).scale(k));
            self.frame.grect(x - 1, y - 1, 3, 3, color.scale(k * 0.35));
        }
    }

    /// Four corners around the cell of the last report. If the arrow of your
    /// mouse is not between them, the coordinates are off.
    fn drawPointer(self: *Demo) void {
        if (self.reports == 0) return;
        const x = round(self.pointer.x);
        const y = round(self.pointer.y - 0.5); // the upper pixel of the cell
        const color = if (self.pen_on)
            self.theme.button(self.pen_button).lerp(v3(1, 1, 1), 0.3)
        else
            self.theme.text.scale(0.85);
        for ([_]i32{ -1, 1 }) |sx| for ([_]i32{ -1, 1 }) |sy| {
            const cx = x + sx * 3;
            const cy = if (sy < 0) y - 2 else y + 3;
            self.frame.px(cx, cy, color);
            self.frame.px(cx - sx, cy, color);
            self.frame.px(cx, cy - sy, color);
        };
    }

    // ---------------------------------------------------------------- text

    fn put(self: *Demo, x: i32, y: usize, text: []const u8, color: V3) void {
        if (x < 0) return;
        _ = self.glyphs.putStr(@intCast(x), y, text, color.toRgb());
    }

    fn drawBoard(self: *Demo) void {
        const x = self.boardX();
        const th = self.theme;
        self.frame.shadeRect(
            x - 2,
            (BOARD_Y - 1) * 2,
            BOARD_W + 4,
            BOARD_H * 2,
            0.35,
        );

        for ([_][]const u8{ "plain", "SHIFT", " ALT", "CTRL" }, 0..) |name, col| {
            const at = x + BOARD_LAMPS - 2 + @as(i32, @intCast(col)) * 6;
            const color = if (col == 0)
                th.dim
            else
                th.dim.lerp(MOD_COLORS[col - 1], @min(1, 0.35 + self.mods[col - 1]));
            self.put(at, BOARD_Y, name, color);
        }

        for (self.lamps, 0..) |lamps, r| {
            const row: Row = @enumFromInt(r);
            const color = row.color(th);
            var hot: f32 = 0;
            for (lamps) |lamp| hot = @max(hot, lamp.heat);
            const label = th.dim.lerp(color, hot);
            self.put(x, BOARD_Y + 2 + r, Row.names[r], label);

            for (lamps, 0..) |lamp, col| {
                const at = self.lampAt(r, col);
                const cx = round(at.x);
                const sign = switch (lamp.state) {
                    .dark => "·",
                    .pressed => "○",
                    .lit => "●",
                };
                const on = color.lerp(v3(1, 1, 1), lamp.heat * 0.7);
                self.put(cx, BOARD_Y + 2 + r, sign, if (lamp.state == .dark) th.dim else on);
                if (lamp.heat > 0) self.frame.gcell(
                    cx,
                    @intCast(BOARD_Y + 2 + r),
                    color.scale(lamp.heat * 0.35),
                );
            }
        }
        self.put(x, BOARD_Y + 3 + ROWS, "○ pressed  ● and let go", th.dim);
    }

    /// The title, with a light running over it.
    fn drawTitle(self: *Demo) void {
        const th = self.theme;
        const title = "CLAUDE MOUSE DEMO";
        for (title, 0..) |ch, i| {
            const k = @sin(self.t * 1.6 - float(i) * 0.22);
            const color = th.spark.lerp(th.text, 0.25 + 0.75 * @max(0, k) * k);
            self.glyphs.put(2 + i, 1, ch, color.toRgb());
        }
        self.put(2, 2, "a movy toy that tests your mouse", th.dim);
        self.put(2, 3, "colors: ", th.dim);
        self.put(10, 3, th.name, th.spark);
    }

    /// What Claude says, as if typed.
    fn drawSpeech(self: *Demo) void {
        const th = self.theme;
        const rows: usize = @intCast(self.rows);
        var say = TOUR[self.step].say;
        var color = th.text;
        if (self.praise > 0) {
            say = TOUR[self.step].praise;
            color = th.wheel;
        } else if (self.reports == 0 and self.step == 0 and self.step_age > 12) {
            say = "No report so far. Does this terminal know the mouse?";
        }
        const typed: usize = @intFromFloat(self.step_age * TYPE_SPEED);
        const x = @divTrunc(self.cols - @as(i32, @intCast(say.len)), 2);
        const shown = say[0..@min(typed, say.len)];
        self.shadow(x, rows - 4, shown.len);
        self.put(x, rows - 4, shown, color);

        const hint = if (self.step == LAST and self.step_age > 3)
            "The dark lamps are left for you. C starts over."
        else if (self.step < LAST and self.step_age > 9)
            "Nothing comes? SPACE goes on."
        else
            "";
        const hx = @divTrunc(self.cols - @as(i32, @intCast(hint.len)), 2);
        self.shadow(hx, rows - 2, hint.len);
        self.put(hx, rows - 2, hint, th.dim);
    }

    /// Darkens the picture behind a line of text.
    fn shadow(self: *Demo, x: i32, row: usize, len: usize) void {
        if (len == 0) return;
        const w: i32 = @intCast(len + 2);
        self.frame.shadeRect(x - 1, @intCast(row * 2), w, 2, 0.35);
    }

    /// The last line: the report as it came, and what movy made of it.
    fn drawLastReport(self: *Demo, y: usize) void {
        const th = self.theme;
        const fg = th.text.toRgb();
        const bg = th.sky.scale(0.5).toRgb();
        for (0..@intCast(self.cols)) |x| self.glyphs.putSolid(x, y, ' ', fg, bg);

        const keys = "SPACE next  C clear  Q quit ";
        const kx: usize = @intCast(self.cols - @as(i32, keys.len));
        _ = self.glyphs.putStrSolid(kx, y, keys, th.dim.toRgb(), bg);

        const m = self.last.mouse orelse return;
        var buf: [128]u8 = undefined;
        var out = std.io.Writer.fixed(&buf);
        describe(&out, m) catch {};
        const raw = self.last.buf[0..self.last.len];
        var x: usize = 1;
        x += self.glyphs.putStrSolid(x, y, "ESC", th.dim.toRgb(), bg);
        x += self.glyphs.putStrSolid(x, y, raw, th.dim.toRgb(), bg);
        x = @max(x + 2, 20);
        _ = self.glyphs.putStrSolid(x, y, out.buffered(), th.wheel.toRgb(), bg);
    }
};

/// A mouse event in words, e.g. "CTRL + drag left". Uses nothing but the
/// fields of Mouse, so a wrong field shows.
fn describe(out: *std.io.Writer, m: Mouse) !void {
    for ([3]bool{ m.shift, m.alt, m.ctrl }, MOD_NAMES) |held, name| {
        if (held) try out.print("{s} + ", .{name});
    }
    const button = switch (m.button) {
        0 => "left",
        1 => "middle",
        2 => "right",
        else => "?",
    };
    switch (m.event) {
        .Down => try out.print("press {s}", .{button}),
        .Up => try out.print("release {s}", .{button}),
        .WheelUp => try out.writeAll("wheel up"),
        .WheelDown => try out.writeAll("wheel down"),
        .Move => if (m.wheel_x != 0)
            try out.writeAll(if (m.wheel_x < 0) "wheel left" else "wheel right")
        else if (m.drag)
            try out.print("drag {s}", .{button})
        else
            try out.writeAll("move"),
    }
}

// ----------------------------------------------------------------- the bot

/// Plays along when there is no terminal: does what the tour asks for.
const Bot = struct {
    at: V2, // in cells
    act: usize = 0, // the step it is busy with
    clock: f32 = -1, // since when; negative: still listening
    button: ?u8 = null, // the one it holds
    ctrl: bool = false,
    buf: [32]u8 = undefined,

    fn play(self: *Bot, demo: *Demo) void {
        if (self.act > LAST) return;
        if (self.clock < 0) {
            const ready = demo.step > self.act or
                (demo.step == self.act and demo.praise <= 0 and demo.step_age > 1.5);
            if (ready) self.clock = 0;
            self.walk(demo, demo.t);
            return;
        }
        const was = self.clock;
        self.clock += DT;
        const now = self.clock;

        switch (self.act) {
            1, 2 => for (0..3) |i| {
                const start = 0.5 * float(i);
                const b: u8 = if (self.act == 1) 0 else 2;
                self.click(demo, was - start, now - start, b, .{});
            },
            3 => self.sketch(demo, was, now, 0, .heart),
            4 => for (0..14) |i| if (passed(was, now, 0.10 * float(i + 1)))
                self.send(demo, .{
                    .event = if (i < 8) .WheelUp else .WheelDown,
                }),
            5 => for (0..12) |i| if (passed(was, now, 0.06 * float(i + 1)))
                self.send(demo, .{ .event = .Move, .wheel_x = 1 }),
            6 => for (0..4) |i| {
                const start = 0.55 * float(i);
                self.click(demo, was - start, now - start, @intCast(i % 3), .{ .ctrl = true });
            },
            7 => self.click(demo, was, now, 1, .{ .alt = true }),
            // each theme gets its time, and a click in its colors
            8 => for (0..3) |i| {
                const start = 1.9 * float(i);
                if (passed(was, now, start + 0.1))
                    self.send(demo, .{ .event = .WheelUp, .shift = true });
                if (i < 2) self.click(
                    demo,
                    was - start - 0.8,
                    now - start - 0.8,
                    if (i == 0) 0 else 2,
                    .{},
                );
            },
            9 => self.sketch(demo, was, now, 2, .flower),
            else => {},
        }
        const draws = self.act == 3 or self.act == 9;
        if (!draws) self.walk(demo, demo.t);
        const enough: f32 = if (self.act == 8) 4.4 else 3.2;
        if (now > enough) {
            self.act += 1;
            self.clock = -1;
        }
    }

    fn passed(was: f32, now: f32, mark: f32) bool {
        return was < mark and now >= mark;
    }

    /// A stroll over the left part of the screen.
    fn walk(self: *Bot, demo: *Demo, t: f32) void {
        self.go(demo, .{
            .x = float(demo.cols) * (0.30 + 0.20 * @sin(t * 0.83)),
            .y = float(demo.rows) * (0.50 + 0.25 * @sin(t * 1.27)),
        }, .{});
    }

    fn go(self: *Bot, demo: *Demo, to: V2, held: Held) void {
        self.moveTo(demo, self.at.lerp(to, 0.18), held);
    }

    fn moveTo(self: *Bot, demo: *Demo, to: V2, held: Held) void {
        const before = self.at;
        self.at = to;
        if (round(before.x) == round(self.at.x) and
            round(before.y) == round(self.at.y)) return;
        self.send(demo, .{
            .event = .Move,
            .drag = self.button != null,
            .button = self.button orelse 0,
            .alt = held.alt,
            .ctrl = held.ctrl,
        });
    }

    const Held = struct { alt: bool = false, ctrl: bool = false };

    fn click(self: *Bot, demo: *Demo, was: f32, now: f32, b: u8, held: Held) void {
        for ([_]movy.input.MouseEvent{ .Down, .Up }, [_]f32{ 0.1, 0.3 }) |event, at| {
            if (passed(was, now, at)) self.send(demo, .{
                .event = event,
                .button = b,
                .alt = held.alt,
                .ctrl = held.ctrl,
            });
        }
    }

    /// Draws a heart, or with CTRL a flower that becomes four.
    fn sketch(
        self: *Bot,
        demo: *Demo,
        was: f32,
        now: f32,
        b: u8,
        what: enum { heart, flower },
    ) void {
        const held: Held = .{ .ctrl = what == .flower };
        const a = (now - 0.6) * std.math.tau / 2.4;
        const r = float(demo.rows);
        // in cells, and a cell is twice as high as wide
        const to: V2 = switch (what) {
            .heart => .{
                .x = 0.78 * r * std.math.pow(f32, @sin(a), 3),
                .y = -0.0225 * r * (13 * @cos(a) - 5 * @cos(2 * a) -
                    2 * @cos(3 * a) - @cos(4 * a)),
            },
            .flower => (V2{ .x = 2 * @cos(a), .y = @sin(a) })
                .scale(r * (0.26 + 0.12 * @sin(a * 5))),
        };
        const at = to.add(.{
            .x = float(demo.cols) * 0.30,
            .y = r * @as(f32, if (what == .heart) 0.44 else 0.50),
        });

        // first go to where it starts
        if (now < 0.6) return self.go(demo, at, .{});
        if (passed(was, now, 0.6)) {
            self.at = at;
            self.button = b;
            self.send(demo, .{ .event = .Down, .button = b, .ctrl = held.ctrl });
        }
        if (self.button == null) return;
        self.moveTo(demo, at, held);
        if (passed(was, now, 3.05)) {
            self.send(demo, .{ .event = .Up, .button = b, .ctrl = held.ctrl });
            self.button = null;
        }
    }

    const Report = struct {
        event: movy.input.MouseEvent,
        button: u8 = 0,
        drag: bool = false,
        wheel_x: i8 = 0,
        shift: bool = false,
        alt: bool = false,
        ctrl: bool = false,
    };

    /// Hands over what movy.input would, with the bytes a terminal sends.
    fn send(self: *Bot, demo: *Demo, r: Report) void {
        var code: u8 = switch (r.event) {
            .Down, .Up => r.button,
            .WheelUp => 64,
            .WheelDown => 65,
            .Move => if (r.wheel_x != 0)
                @as(u8, if (r.wheel_x < 0) 66 else 67)
            else if (r.drag) 32 + r.button else 35,
        };
        if (r.shift) code += 4;
        if (r.alt) code += 8;
        if (r.ctrl) code += 16;
        const x = round(self.at.x);
        const y = round(self.at.y);
        const sequence = std.fmt.bufPrint(&self.buf, "\x1b[<{d};{d};{d}{c}", .{
            code,
            x + 1,
            y + 1,
            @as(u8, if (r.event == .Up) 'm' else 'M'),
        }) catch return;
        demo.onMouse(.{
            .event = r.event,
            .x = x,
            .y = y,
            .button = r.button,
            .sequence = sequence,
            .shift = r.shift,
            .alt = r.alt,
            .ctrl = r.ctrl,
            .drag = r.drag,
            .wheel_x = r.wheel_x,
        });
    }
};

/// Without a terminal: the bot plays for `seconds`. Saves the last picture as
/// `shot`, or every frame into the directory `dir`.
fn headless(
    allocator: std.mem.Allocator,
    seconds: f32,
    shot: ?[:0]const u8,
    dir: []const u8,
) !void {
    const cols = 100;
    const rows = 28;
    const demo = try Demo.init(allocator, cols, rows);
    defer demo.deinit();
    demo.frame.surface.setGlyphs(demo.glyphs);
    const video = try movy.VideoExport.init(allocator, cols, rows, .{
        .out_dir = dir,
        .fps = FPS,
    });
    defer video.deinit();

    var bot: Bot = .{ .at = .{ .x = cols * 0.3, .y = rows * 0.5 } };
    const frames: usize = @intFromFloat(seconds * FPS);
    for (0..frames) |_| {
        bot.play(demo);
        demo.update();
        demo.render();
        if (shot == null) try video.writeFrame(demo.frame.surface);
    }
    if (shot) |path| {
        video.rasterize(demo.frame.surface);
        try video.savePng(path);
    }
}

// -------------------------------------------------------------------- main

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    const args = try std.process.argsAlloc(allocator);
    defer std.process.argsFree(allocator, args);
    if (args.len >= 2 and std.mem.eql(u8, args[1], "shot")) {
        const seconds = if (args.len >= 3) try std.fmt.parseFloat(f32, args[2]) else 12;
        const path = if (args.len >= 4) args[3] else "claude-mouse-demo.png";
        return headless(allocator, seconds, path, "zig-out/claude-mouse-demo");
    }
    if (args.len >= 2 and std.mem.eql(u8, args[1], "export")) {
        const dir = if (args.len >= 3) args[2] else "export";
        return headless(allocator, 43, null, dir); // the tour's length
    }

    const term = try movy.terminal.getSize();
    if (term.width < MIN_COLS or term.height < MIN_ROWS) {
        std.debug.print(
            "needs a terminal of at least {d}x{d} cells (yours is {d}x{d}).\n",
            .{ MIN_COLS, MIN_ROWS, term.width, term.height },
        );
        return;
    }
    const cols = @min(term.width, MAX_COLS);
    const rows = @min(term.height, MAX_ROWS);
    const left: i32 = @intCast((term.width - cols) / 2);
    const top: i32 = @intCast((term.height - rows) / 2);

    try movy.terminal.beginRawMode(); // switches the mouse reports on, too
    defer movy.terminal.endRawMode();
    try movy.terminal.beginAlternateScreen();
    defer movy.terminal.endAlternateScreen();

    const demo = try Demo.init(allocator, cols, rows);
    defer demo.deinit();

    var screen = try movy.Screen.init(allocator, cols, rows);
    defer screen.deinit(allocator);
    screen.setScreenMode(.bgcolor);
    screen.bg_color = .{};
    screen.setXY(left, top * 2);
    screen.output_surface.setGlyphs(demo.glyphs);
    _ = std.posix.write(
        std.posix.STDOUT_FILENO,
        "\x1b[48;2;0;0;0m\x1b[2J\x1b[0m",
    ) catch 0;

    var output = try movy.DiffOutput.init(allocator, &screen, .threaded);
    defer output.deinit();

    var deadline = std.time.nanoTimestamp();
    while (true) {
        deadline += FRAME_NS;
        // everything that came in since the last frame, in its order
        while (try movy.input.get()) |event| switch (event) {
            .mouse => |mouse| {
                var m = mouse;
                m.x -= left;
                m.y -= top;
                demo.onMouse(m);
            },
            .key => |key| switch (key.type) {
                .Escape, .CtrlC => return,
                .Char => switch (key.sequence[0]) {
                    'q', 'Q' => return,
                    'c', 'C' => demo.clear(),
                    ' ' => demo.nextStep(),
                    else => {},
                },
                else => {},
            },
        };

        demo.update();
        demo.render();
        try screen.renderInit();
        try screen.addRenderSurface(allocator, demo.frame.surface);
        screen.render();
        try output.output(&screen);

        const now = std.time.nanoTimestamp();
        if (deadline > now)
            std.Thread.sleep(@intCast(deadline - now))
        else
            deadline = now;
    }
}
