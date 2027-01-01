const std = @import("std");

const c = @cImport({
    @cInclude("termios.h");
    @cInclude("poll.h");
    @cInclude("unistd.h");
});

pub const KeyType = enum {
    Char, // Regular printable char (e.g., 'a', '1')
    Enter, // Enter/Return key (ASCII 13 or \n)
    Escape, // Single ESC key (\x1b)
    CtrlC, // Ctrl+C (ASCII 0x03)
    Up, // Arrow Up (\x1b[A)
    Down, // Arrow Down (\x1b[B)
    Right, // Arrow Right (\x1b[C)
    Left, // Arrow Left (\x1b[D)
    CtrlLeft, // \x1b[1;5D
    CtrlRight, // \x1b[1;5C
    CtrlUp, // \x1b[1;5A
    CtrlDown, // \x1b[1;5B
    CtrlHome, // \x1b[1;5H
    CtrlEnd, // \x1b[1;5F
    CtrlChar, // Ctrl+printable (kitty CSI-u / legacy C0 byte); sequence
    // holds the LOWERCASE letter itself, never the control byte
    AltChar, // Alt+printable (kitty CSI-u only - legacy input spells it
    // as an ESC prefix, which no parser can tell from a real Escape
    // followed by typing). Sequence holds the LOWERCASE character, and
    // `shift` carries the other half of Alt+Shift+X. It gets its own
    // type for the same reason CtrlChar has one: an alt chord is a
    // COMMAND, and a consumer that routes `.Char` into a text field or
    // a piano must never see it.
    ShiftLeft, // \x1b[1;2D
    ShiftRight, // \x1b[1;2C
    ShiftUp, // \x1b[1;2A
    ShiftDown, // \x1b[1;2B
    ShiftHome, // \x1b[1;2H
    ShiftEnd, // \x1b[1;2F
    F1, // F1 key (\x1bOP)
    F2, // F2 key (\x1bOQ)
    F3, // F3 key (\x1bOR)
    F4, // F4 key (\x1bOS)
    F5, // F5 key (\x1b[15~)
    F6, // F6 key (\x1b[17~)
    F7, // F7 key (\x1b[18~)
    F8, // F8 key (\x1b[19~)
    F9, // F9 key (\x1b[20~)
    F10, // F10 key (\x1b[21~)
    F11, // F11 key (\x1b[23~)
    F12, // F12 key (\x1b[24~)
    PageUp, // Page Up (\x1b[5~)
    PageDown, // Page Down (\x1b[6~)
    Home, // Home (\x1b[H)
    End, // End (\x1b[F)
    Backspace,
    Delete,
    Insert, // Insert (\x1b[2~)
    Tab, // Tab key (\x09)
    ShiftTab, // Tab key (\x1b[Z)
    PrintScreen,
    Pause,
    ShiftPrintScreen,
    ShiftPause,
    CtrlPrintScreen,
    CtrlPause,
    Other, // Unknown sequence
};

pub const KeyEvent = enum {
    Press,
    Repeat,
    Release,
};

pub const Key = struct {
    type: KeyType,
    sequence: []const u8,
    // Only terminals speaking the kitty keyboard protocol (enabled
    // via enableKittyKeyboard) report Repeat/Release; legacy input
    // always arrives as Press.
    event: KeyEvent = .Press,
    // Shift held on a .Char key. Shifted LETTERS already arrive as
    // their shifted codepoint, so this only carries what the byte
    // itself cannot say - Shift+SPACE above all, which legacy input
    // physically cannot distinguish from a bare space (both are one
    // 0x20 byte), so it stays false there.
    shift: bool = false,
    // Alt/Ctrl held on keys whose TYPE does not already encode them
    // (F-keys above all: CSI 20;3~ is Alt+F9). Arrows keep their
    // dedicated Ctrl*/Shift* types; Ctrl+printables keep .CtrlChar.
    // Only kitty/xterm modifier-parameter forms can set these - bare
    // legacy sequences carry no modifier field and stay false.
    alt: bool = false,
    ctrl: bool = false,
};

/// Enables the kitty keyboard protocol (progressive enhancement
/// flags 1|2|8: disambiguate escape codes, report event types,
/// report all keys as escape codes). Supporting terminals (kitty,
/// ghostty, wezterm, foot, recent iterm2) then deliver press, repeat
/// and release events; others silently ignore this. Call after
/// entering the alternate screen so the flag push lands on its
/// keyboard stack, and pair with disableKittyKeyboard before
/// leaving it. Note: while enabled, shifted text keys report their
/// base codepoint (e.g. 'a' for Shift+A).
pub fn enableKittyKeyboard() void {
    _ = std.posix.write(std.posix.STDOUT_FILENO, "\x1b[>11u") catch {};
    kitty_on = kitty_supported;
}

/// Pops the kitty keyboard protocol flags pushed by
/// enableKittyKeyboard.
pub fn disableKittyKeyboard() void {
    _ = std.posix.write(std.posix.STDOUT_FILENO, "\x1b[<u") catch {};
    kitty_on = false;
}

/// Autodetects kitty keyboard protocol support. Must be called in raw
/// mode, before enableKittyKeyboard and before the main input loop.
///
/// The handshake: emit the flags query `CSI ? u` immediately followed by
/// Primary Device Attributes `CSI c`. Every terminal answers DA; only
/// terminals implementing the kitty protocol answer the flags query
/// (`CSI ? <flags> u`), and they answer it first. So the DA reply doubles
/// as the end-of-detection marker - no fixed sleep needed in the common
/// case (timeout_ms only bounds the wait if DA never arrives).
///
/// All replies are consumed so they never reach get(). Keystrokes in front
/// of them are skipped, whatever follows them is kept for get(). Returns
/// true if the protocol is supported.
pub fn detectKittyKeyboard(timeout_ms: u32) bool {
    _ = std.posix.write(std.posix.STDOUT_FILENO, "\x1b[?u\x1b[c") catch
        return false;

    var buf: [256]u8 = undefined;
    var len: usize = 0;
    var waited: u32 = 0;
    const step: u32 = 20;

    while (waited < timeout_ms) {
        var fds = [_]c.pollfd{
            .{ .fd = c.STDIN_FILENO, .events = c.POLLIN, .revents = 0 },
        };
        const ready = c.poll(&fds, 1, @intCast(step));
        waited += step;
        if (ready <= 0) continue;

        const n = c.read(c.STDIN_FILENO, buf[len..].ptr, buf.len - len);
        if (n <= 0) continue;
        len += @intCast(n);

        if (scanKittyReply(buf[0..len])) |reply| {
            kitty_supported = reply.supported;
            _ = queue.push(buf[reply.len..len], nowMs());
            return reply.supported;
        }
        if (len >= buf.len - 8) break; // overflow guard (key mashing)
    }
    return false;
}

const KittyReply = struct {
    supported: bool,
    len: usize, // up to and including the DA reply
};

/// Pure scanner for the detect handshake replies. Returns whether the
/// kitty flags report appeared once the DA terminator is seen, or null if
/// DA has not arrived yet (caller should read more). Interleaved
/// keystrokes and partial sequences are ignored.
fn scanKittyReply(buf: []const u8) ?KittyReply {
    var kitty = false;
    var i: usize = 0;
    while (i + 1 < buf.len) {
        if (buf[i] == 0x1b and buf[i + 1] == '[') {
            var j = i + 2;
            while (j < buf.len and (buf[j] < 0x40 or buf[j] > 0x7e)) j += 1;
            if (j >= buf.len) return null; // incomplete; read more
            const private = i + 2 < buf.len and buf[i + 2] == '?';
            if (private and buf[j] == 'u') kitty = true;
            if (buf[j] == 'c') // DA terminator
                return .{ .supported = kitty, .len = j + 1 };
            i = j + 1;
        } else {
            i += 1;
        }
    }
    return null;
}

pub const MouseEvent = enum {
    Down, // Button press
    Up, // Button release
    WheelUp, // Wheel scroll up
    WheelDown, // Wheel scroll down
    Move, // Cursor movement; also the wheel sideways, see Mouse.wheel_x
};

pub const Mouse = struct {
    event: MouseEvent,
    x: i32,
    y: i32,
    // 0 left, 1 middle, 2 right: the button of a Down or Up, and the one
    // held during a drag. 0 for everything else.
    button: u8,
    sequence: []const u8,
    // Keys held with the mouse. Most terminals keep SHIFT with a button
    // for selecting text and do not report it at all. Like the fields
    // below, never set by the Windows code.
    shift: bool = false,
    alt: bool = false,
    ctrl: bool = false,
    // A Move with a button held; `button` says which.
    drag: bool = false,
    // The wheel sideways: -1 left, 1 right, else 0. Its event is .Move,
    // as it always was: two more values in MouseEvent would break every
    // switch over it.
    wheel_x: i8 = 0,
};

pub const InputEvent = union(enum) {
    key: Key,
    mouse: Mouse,
};

// Used by the Windows code only; everything else reads through `queue`.
var input_buffer: [512]u8 = undefined;
var input_len: usize = 0;

// Holds UTF-8 text synthesized from kitty CSI-u codepoints so that
// Key.sequence stays a plain character for .Char keys. Valid until
// the next input call, same contract as the queue's bytes.
var synth_buffer: [4]u8 = undefined;
var legacy_ctrl_buf: [1]u8 = undefined; // C0 byte -> its letter

/// How long a bare ESC waits for the rest of a sequence before it counts
/// as the ESC key. Long enough for a sequence that arrives in two parts,
/// short enough not to be felt.
const esc_wait_ms: u64 = 25;

/// The same with the kitty protocol on. There the ESC key is `CSI 27 u`,
/// so a bare ESC is half a sequence and gets far more time. It still ends:
/// a terminal that drops the protocol while the app runs (a reset, another
/// screen's keyboard stack) must not leave the user without an ESC key.
const esc_wait_kitty_ms: u64 = 500;

// Set by detectKittyKeyboard and enable/disableKittyKeyboard.
var kitty_supported = false;
var kitty_on = false;

/// Bytes at the front of the queue that belong together.
const Piece = struct {
    len: usize,
    kind: enum {
        byte, // a key of its own: a character, a control byte, ESC
        csi, // ESC [ ... final byte: a key or a mouse report
        ss3, // ESC O x: F1-F4
        broken, // a CSI sequence cut off by something else; no event
    },
};

/// Finds where the first event in bytes ends, or null while the sequence
/// it starts with is not complete. Later bytes never change the answer for
/// earlier ones, so it does not matter how the terminal's output was cut
/// into reads.
fn split(bytes: []const u8) ?Piece {
    if (bytes.len == 0) return null;
    const one: Piece = .{ .len = 1, .kind = .byte };
    if (bytes[0] != 0x1b) return one;
    if (bytes.len == 1) return null;

    switch (bytes[1]) {
        '[' => {
            for (bytes[2..], 2..) |b, i| switch (b) {
                0x20...0x3f => {}, // parameters and intermediates
                0x40...0x7e => return .{ .len = i + 1, .kind = .csi },
                // Nothing at all behind `ESC [`: that was typed, ESC and
                // then a bracket (or Alt+[).
                else => return if (i == 2)
                    one
                else
                    .{ .len = i, .kind = .broken },
            };
            return null;
        },
        'O' => {
            if (bytes.len == 2) return null;
            return switch (bytes[2]) {
                0x20...0x7e => .{ .len = 3, .kind = .ss3 },
                else => one,
            };
        },
        else => return one,
    }
}

/// True for a report of mouse movement with no button held, whatever
/// modifier keys are.
fn isHover(bytes: []const u8) bool {
    const code = mouseCode(bytes) orelse return false;
    return code.kind == .button and code.motion and code.low == 3 and
        parseMouse(bytes) != null;
}

/// True if bytes start with two hover reports in a row. The first one says
/// where the mouse no longer is. An app that takes one event per frame
/// would otherwise fall behind a moving mouse, and its keys with it.
fn isOutdated(bytes: []const u8, first: Piece) bool {
    if (!isHover(bytes[0..first.len])) return false;
    const rest = bytes[first.len..];
    const second = split(rest) orelse return false;
    return isHover(rest[0..second.len]);
}

/// The bytes that came from the terminal and are not handed out yet. New
/// ones only ever go behind the unread ones, and events are taken from the
/// front in the order they came: a slow frame delays keys, it does not
/// lose them. Knows neither stdin nor the clock, so it can be tested.
const Queue = struct {
    // Larger than what a tty holds back (1024 on macOS, 4096 on Linux), so
    // that getMouse() has room for the keys it steps over.
    buf: [4096]u8 = undefined,
    start: usize = 0,
    end: usize = 0,
    /// When the newest bytes came in, in milliseconds.
    stamp: u64 = 0,

    /// Moves the unread bytes to the front of the buffer and returns the
    /// free space behind them. Ends the life of the last event's sequence.
    fn room(self: *Queue) []u8 {
        const unread = self.buf[self.start..self.end];
        std.mem.copyForwards(u8, &self.buf, unread);
        self.start = 0;
        self.end = unread.len;
        return self.buf[self.end..];
    }

    /// Takes over n bytes that were written into room().
    fn commit(self: *Queue, n: usize, now_ms: u64) void {
        self.end += n;
        self.stamp = now_ms;
    }

    /// Appends bytes and returns how many of them fit.
    fn push(self: *Queue, bytes: []const u8, now_ms: u64) usize {
        const free = self.room();
        const n = @min(free.len, bytes.len);
        @memcpy(free[0..n], bytes[0..n]);
        self.commit(n, now_ms);
        return n;
    }

    /// The next complete event, or null when there is none.
    fn next(self: *Queue) ?InputEvent {
        while (self.start < self.end) {
            const unread = self.buf[self.start..self.end];
            const piece = split(unread) orelse {
                // Fills the whole buffer and still has no end: not a key,
                // and nothing could ever be read behind it.
                if (unread.len == self.buf.len) self.start = self.end;
                return null;
            };
            const bytes = unread[0..piece.len];
            self.start += piece.len;
            if (isOutdated(unread, piece)) continue;

            switch (piece.kind) {
                .byte => return .{ .key = parseByte(bytes) },
                .ss3 => return .{ .key = parseSequence(bytes) },
                .csi => {
                    if (bytes[2] != '<')
                        return .{ .key = parseSequence(bytes) };
                    if (parseMouse(bytes)) |mouse|
                        return .{ .mouse = mouse };
                },
                .broken => {},
            }
        }
        return null;
    }

    /// The next complete mouse report. Keys in front of it stay queued.
    fn nextMouse(self: *Queue) ?Mouse {
        var at = self.start;
        while (split(self.buf[at..self.end])) |piece| {
            const stop = at + piece.len;
            if (parseMouse(self.buf[at..stop]) != null) {
                const outdated = isOutdated(self.buf[at..self.end], piece);
                // Bring the report to the front, the keys move behind it.
                const span = self.buf[self.start..stop];
                std.mem.rotate(u8, span, at - self.start);
                self.start += piece.len;
                if (!outdated) return parseMouse(span[0..piece.len]);
            }
            at = stop;
        }
        return null;
    }

    /// The ESC key of a terminal without the kitty protocol is a bare
    /// 0x1b, the same byte every sequence starts with. Only time tells
    /// them apart: after wait_ms without another byte it was the key. The
    /// same goes for `ESC [` and `ESC O`, which can be typed. A sequence
    /// that got any further is no typing and keeps waiting for its end.
    fn loneEscape(self: *Queue, now_ms: u64, wait_ms: u64) ?Key {
        const unread = self.buf[self.start..self.end];
        if (unread.len == 0 or unread.len > 2) return null;
        if (split(unread) != null) return null;
        if (now_ms -| self.stamp < wait_ms) return null;
        self.start += 1;
        return parseByte(unread[0..1]);
    }
};

var queue: Queue = .{};

/// Gets the next key or mouse event from the terminal, in the order they
/// came, returning null if none is available. Never waits.
///
/// Call it in a loop until it returns null, once per frame: an app that
/// takes a single event per frame falls behind when more than that arrive.
/// Of several mouse movements waiting in a row, only the last is reported;
/// clicks, the wheel and movement with a button held are all there.
///
/// Without the kitty protocol, the ESC key cannot be told from the start
/// of a sequence right away: it arrives with the first call that comes
/// 25 ms or more after it was read.
///
/// The returned sequence is valid only until the next call to this
/// or related functions.
pub fn get() !?InputEvent {
    const builtin = @import("builtin");
    if (builtin.os.tag == .windows) {
        if (try getKeyWindows()) |key| return .{ .key = key };
        if (try getMouseWindows()) |mouse| return .{ .mouse = mouse };
        return null;
    }

    while (true) {
        if (queue.next()) |event| return event;
        if (!try fillQueue()) break;
    }
    const wait_ms = if (kitty_on) esc_wait_kitty_ms else esc_wait_ms;
    if (queue.loneEscape(nowMs(), wait_ms)) |key| return .{ .key = key };
    return null;
}

/// Gets a mouse event non-blockingly, returning null if no mouse input is
/// available. Keys that came before it are kept for get(), so an app that
/// only wants the mouse still has to call get() now and then: once the
/// keys fill the buffer, no further mouse event fits in. The returned
/// sequence is valid only until the next call to this or related functions.
pub fn getMouse() !?Mouse {
    const builtin = @import("builtin");
    if (builtin.os.tag == .windows) return try getMouseWindows();

    while (true) {
        if (queue.nextMouse()) |mouse| return mouse;
        if (!try fillQueue()) return null;
    }
}

/// Reads what the terminal has sent into the queue, without waiting.
/// Returns false if there was nothing, or no room for it.
fn fillQueue() !bool {
    const builtin = @import("builtin");
    if (builtin.os.tag != .linux and builtin.os.tag != .macos) {
        return error.NoTermiosSupport;
    }

    const free = queue.room();
    if (free.len == 0) return false;

    var fds: [1]c.pollfd = .{
        .{ .fd = c.STDIN_FILENO, .events = c.POLLIN, .revents = 0 },
    };
    const ready = c.poll(&fds, 1, 0);
    if (ready < 0) return error.PollFailed;
    if (ready == 0) return false;

    const n = c.read(c.STDIN_FILENO, free.ptr, free.len);
    if (n < 0) return error.ReadFailed;
    if (n == 0) return false;
    queue.commit(@intCast(n), nowMs());
    return true;
}

fn nowMs() u64 {
    const ts = std.posix.clock_gettime(.MONOTONIC) catch return 0;
    return @as(u64, @intCast(ts.sec)) * 1000 +
        @as(u64, @intCast(ts.nsec)) / 1_000_000;
}

/// The first number of an SGR mouse report, which is a sum of these bits.
const MouseCode = packed struct(u8) {
    low: u2, // which button or wheel direction; 3 with .button: none
    shift: bool,
    alt: bool,
    ctrl: bool,
    motion: bool,
    kind: enum(u2) {
        button, // left, middle, right
        wheel, // up, down, left, right
        extra, // the buttons on the side of some mice
        _,
    },
};

fn mouseCode(bytes: []const u8) ?MouseCode {
    if (!std.mem.startsWith(u8, bytes, "\x1b[<")) return null;
    const end = std.mem.indexOfScalar(u8, bytes, ';') orelse return null;
    const number = std.fmt.parseInt(u8, bytes[3..end], 10) catch return null;
    return @bitCast(number);
}

/// Parses an SGR mouse report, `ESC [ < code ; x ; y M` (or `m`).
/// Returns null for anything else.
fn parseMouse(bytes: []const u8) ?Mouse {
    const code = mouseCode(bytes) orelse return null;
    const final = bytes[bytes.len - 1];
    if (final != 'M' and final != 'm') return null;

    var fields = std.mem.splitScalar(u8, bytes[3 .. bytes.len - 1], ';');
    _ = fields.next(); // the code
    const x: i32 = std.fmt.parseInt(u31, fields.next() orelse "", 10) catch
        return null;
    const y: i32 = std.fmt.parseInt(u31, fields.next() orelse "", 10) catch
        return null;

    var mouse: Mouse = .{
        .event = .Move,
        .x = x - 1,
        .y = y - 1,
        .button = 0,
        .sequence = bytes,
        .shift = code.shift,
        .alt = code.alt,
        .ctrl = code.ctrl,
    };
    switch (code.kind) {
        .button => if (code.low != 3) {
            mouse.button = code.low;
            mouse.drag = code.motion;
            if (!code.motion)
                mouse.event = if (final == 'M') .Down else .Up;
        },
        .wheel => if (!code.motion) switch (code.low) {
            0 => mouse.event = .WheelUp,
            1 => mouse.event = .WheelDown,
            2 => mouse.wheel_x = -1,
            3 => mouse.wheel_x = 1,
        },
        // Nothing to tell them by yet, and a plain Down would be taken
        // for the left button.
        .extra, _ => {},
    }
    return mouse;
}

const ParsedKitty = struct {
    key: Key,
    consumed: usize,
};

// Parses one kitty keyboard protocol sequence at the start of bytes:
//   CSI code[:alts] [; mods[:event] [; text]] u   (CSI-u keys)
//   CSI 1 ; mods[:event] {A,B,C,D,H,F}            (arrows, home, end)
//   CSI num [; mods[:event]] ~                    (del, pgup, F5-F12)
// Returns null when bytes are not a kitty sequence (plain CSI forms
// without parameters fall through to the legacy parser).
fn parseKittyKey(bytes: []const u8) ?ParsedKitty {
    if (bytes.len < 4) return null;
    if (bytes[0] != 0x1b or bytes[1] != '[') return null;

    var i: usize = 2;
    while (i < bytes.len) : (i += 1) {
        const b = bytes[i];
        const is_param = (b >= '0' and b <= '9') or b == ';' or b == ':';
        if (!is_param) break;
    }
    if (i >= bytes.len or i == 2) return null;

    const terminator = bytes[i];
    const params = bytes[2..i];
    const sequence = bytes[0 .. i + 1];
    const consumed = i + 1;

    var fields = std.mem.splitScalar(u8, params, ';');
    const f0 = fields.next() orelse return null;
    var f0_subs = std.mem.splitScalar(u8, f0, ':');
    const code_str = f0_subs.next() orelse return null;
    if (code_str.len == 0) return null;
    const code = std.fmt.parseInt(u32, code_str, 10) catch return null;

    var mods: u32 = 1;
    var event = KeyEvent.Press;
    if (fields.next()) |f1| {
        var f1_subs = std.mem.splitScalar(u8, f1, ':');
        if (f1_subs.next()) |mods_str| {
            if (mods_str.len > 0) {
                mods = std.fmt.parseInt(u32, mods_str, 10) catch 1;
            }
        }
        if (f1_subs.next()) |event_str| {
            const ev = std.fmt.parseInt(u32, event_str, 10) catch 1;
            event = switch (ev) {
                2 => .Repeat,
                3 => .Release,
                else => .Press,
            };
        }
    }

    const mod_bits: u32 = if (mods > 0) mods - 1 else 0;
    const shift = mod_bits & 1 != 0;
    const alt = mod_bits & 2 != 0;
    const ctrl = mod_bits & 4 != 0;

    switch (terminator) {
        'u' => {
            const key_type: KeyType = switch (code) {
                9 => if (shift) .ShiftTab else .Tab,
                10, 13 => .Enter,
                27 => .Escape,
                8, 127 => .Backspace,
                57361 => if (shift)
                    .ShiftPrintScreen
                else if (ctrl) .CtrlPrintScreen else .PrintScreen,
                57362 => if (shift)
                    .ShiftPause
                else if (ctrl) .CtrlPause else .Pause,
                else => blk: {
                    if (ctrl and (code == 'c' or code == 'C')) {
                        break :blk .CtrlC;
                    }
                    // Ctrl+PRINTABLE gets its own type (the character
                    // is synthesized into sequence below). Letters were
                    // the whole space until an app wanted Ctrl+'-' and
                    // Ctrl+'=' - punctuation used to fall through to
                    // .Other, which no keymap can bind, so widening this
                    // only turns unusable events into usable ones.
                    if (ctrl and !alt and code >= 0x20 and code < 0x7f)
                        break :blk .CtrlChar;
                    // ... and Alt+PRINTABLE its own, for the same
                    // reason. Only a kitty-protocol terminal reports
                    // it (CSI 98;3u = Alt+B); shifted keys report
                    // their BASE codepoint while the protocol is on,
                    // so Alt+Shift+Q arrives as 'q' with shift set.
                    if (alt and !ctrl and code >= 0x20 and code < 0x7f)
                        break :blk .AltChar;
                    // Functional keys (kp, media, modifiers) live in
                    // the unicode private use area.
                    if (code >= 57344 and code <= 63743) break :blk .Other;
                    if (code < 0x20) break :blk .Other;
                    if (ctrl or alt) break :blk .Other;
                    break :blk .Char;
                },
            };

            if (key_type == .Char) {
                // utf8Encode refuses what is no codepoint
                const cp = std.math.cast(u21, code) orelse
                    std.math.maxInt(u21);
                const n = std.unicode.utf8Encode(
                    cp,
                    &synth_buffer,
                ) catch return .{
                    .key = .{
                        .type = .Other,
                        .sequence = sequence,
                        .event = event,
                    },
                    .consumed = consumed,
                };
                return .{
                    .key = .{
                        .type = .Char,
                        .sequence = synth_buffer[0..n],
                        .event = event,
                        .shift = shift,
                    },
                    .consumed = consumed,
                };
            }

            if (key_type == .CtrlChar) {
                synth_buffer[0] =
                    std.ascii.toLower(@as(u8, @intCast(code)));
                return .{
                    .key = .{
                        .type = .CtrlChar,
                        .sequence = synth_buffer[0..1],
                        .event = event,
                    },
                    .consumed = consumed,
                };
            }

            if (key_type == .AltChar) {
                synth_buffer[0] =
                    std.ascii.toLower(@as(u8, @intCast(code)));
                return .{
                    .key = .{
                        .type = .AltChar,
                        .sequence = synth_buffer[0..1],
                        .event = event,
                        // the ONE flag that is not a restatement here:
                        // the character is already lowercased, so
                        // Alt+Shift+Q would otherwise be Alt+Q
                        .shift = shift,
                    },
                    .consumed = consumed,
                };
            }

            return .{
                .key = .{
                    .type = key_type,
                    .sequence = sequence,
                    .event = event,
                    // Backspace, Delete, Enter, Escape, Tab and the
                    // Insert below all pass through here - carrying the
                    // modifiers means Shift+Backspace stops arriving as
                    // a plain Backspace, which is what a pattern editor
                    // needs to tell "delete a row" from "insert one".
                    .shift = shift,
                    .alt = alt,
                    .ctrl = ctrl,
                },
                .consumed = consumed,
            };
        },
        'A', 'B', 'C', 'D', 'H', 'F' => {
            if (!std.mem.eql(u8, code_str, "1")) return null;
            const key_type: KeyType = switch (terminator) {
                'A' => if (ctrl) .CtrlUp else if (shift) .ShiftUp else .Up,
                'B' => if (ctrl)
                    .CtrlDown
                else if (shift) .ShiftDown else .Down,
                'C' => if (ctrl)
                    .CtrlRight
                else if (shift) .ShiftRight else .Right,
                'D' => if (ctrl)
                    .CtrlLeft
                else if (shift) .ShiftLeft else .Left,
                'H' => if (ctrl)
                    .CtrlHome
                else if (shift) .ShiftHome else .Home,
                'F' => if (ctrl)
                    .CtrlEnd
                else if (shift) .ShiftEnd else .End,
                else => .Other,
            };
            return .{
                .key = .{
                    .type = key_type,
                    .sequence = sequence,
                    .event = event,
                    // The arrow family carries its modifiers too now.
                    // Ctrl and Shift already have their own KeyTypes, so
                    // those flags are a restatement - ALT never had one,
                    // and CSI 1;3A used to arrive indistinguishable from
                    // a bare Up. (Same treatment the F-keys got when
                    // Alt+F9/F10 were needed; combining alt with the
                    // other two would otherwise need eight more types.)
                    .shift = shift,
                    .alt = alt,
                    .ctrl = ctrl,
                },
                .consumed = consumed,
            };
        },
        // Kitty encodes F1/F2/F4 as CSI 1;mods {P,Q,S} (F3 moved to
        // CSI 13~ because CSI R collides with the cursor position
        // report). Terminals send these instead of the legacy ESC O x
        // forms while the protocol is active.
        'P', 'Q', 'S' => {
            if (!std.mem.eql(u8, code_str, "1")) return null;
            const key_type: KeyType = switch (terminator) {
                'P' => .F1,
                'Q' => .F2,
                'S' => .F4,
                else => .Other,
            };
            return .{
                .key = .{
                    .type = key_type,
                    .sequence = sequence,
                    .event = event,
                    .shift = shift,
                    .alt = alt,
                    .ctrl = ctrl,
                },
                .consumed = consumed,
            };
        },
        '~' => {
            const key_type: KeyType = switch (code) {
                2 => .Insert,
                3 => .Delete,
                5 => .PageUp,
                6 => .PageDown,
                // 11-14: xterm legacy F1-F4; 13 doubles as kitty's F3
                11 => .F1,
                12 => .F2,
                13 => .F3,
                14 => .F4,
                15 => .F5,
                17 => .F6,
                18 => .F7,
                19 => .F8,
                20 => .F9,
                21 => .F10,
                23 => .F11,
                24 => .F12,
                else => .Other,
            };
            return .{
                .key = .{
                    .type = key_type,
                    .sequence = sequence,
                    .event = event,
                    // xterm sends CSI 21;3~ for Alt+F10 - the same
                    // grammar as kitty, so modifier F-keys work on
                    // both. Bare CSI 21~ has no mods field: all false.
                    .shift = shift,
                    .alt = alt,
                    .ctrl = ctrl,
                },
                .consumed = consumed,
            };
        },
        else => return null,
    }
}

/// Parses a key that is one single byte.
fn parseByte(bytes: []const u8) Key {
    const b = bytes[0];
    // C0 control bytes are Ctrl+letter (raw mode disables IXON, so
    // ^S/^Q arrive too); ^C/^H/^I/^J/^M keep their legacy types
    if ((b >= 0x01 and b <= 0x02) or (b >= 0x04 and b <= 0x07) or
        b == 0x0b or b == 0x0c or (b >= 0x0e and b <= 0x1a))
    {
        legacy_ctrl_buf[0] = 'a' + b - 1;
        return .{ .type = .CtrlChar, .sequence = legacy_ctrl_buf[0..1] };
    }
    return .{
        .type = switch (b) {
            0x03 => .CtrlC,
            0x1b => .Escape,
            0x0d, 0x0a => .Enter,
            0x08, 0x7f => .Backspace,
            0x09 => .Tab,
            else => .Char,
        },
        .sequence = bytes,
    };
}

/// Parses a key that is one complete escape sequence. What movy does not
/// know (device replies, focus reports) is a single .Other.
fn parseSequence(bytes: []const u8) Key {
    // Everything with parameters, in the kitty and the xterm spelling
    if (parseKittyKey(bytes)) |parsed| return parsed.key;

    if (bytes.len != 3) return .{ .type = .Other, .sequence = bytes };
    const key_type: KeyType = if (bytes[1] == 'O') switch (bytes[2]) {
        'P' => .F1,
        'Q' => .F2,
        'R' => .F3,
        'S' => .F4,
        else => .Other,
    } else switch (bytes[2]) {
        'A' => .Up,
        'B' => .Down,
        'C' => .Right,
        'D' => .Left,
        'H' => .Home,
        'F' => .End,
        'Z' => .ShiftTab,
        'P' => .F1, // P/Q/S: kitty's F1/F2/F4 without parameters
        'Q' => .F2,
        'S' => .F4,
        else => .Other,
    };
    return .{ .type = key_type, .sequence = bytes };
}

fn getKeyWindows() !?Key {
    const windows = std.os.windows;
    const stdin = windows.GetStdHandle(windows.STD_INPUT_HANDLE) orelse
        return error.NoStdIn;

    var input_records: [1]windows.INPUT_RECORD = undefined;
    var num_read: u32 = 0;

    if (windows.PeekConsoleInputA(stdin, &input_records, 1, &num_read) == 0) {
        return error.PeekFailed;
    }
    if (num_read == 0) return null;

    if (windows.ReadConsoleInputA(stdin, &input_records, 1, &num_read) == 0) {
        return error.ReadFailed;
    }

    const event = input_records[0];
    if (event.EventType != windows.KEY_EVENT or
        !event.Event.KeyEvent.bKeyDown)
    {
        return null;
    }

    const vk = event.Event.KeyEvent.wVirtualKeyCode;
    const ascii = event.Event.KeyEvent.uChar.AsciiChar;

    // Write directly into input_buffer
    if (vk == windows.VK_ESCAPE) {
        input_buffer[0] = 0x1b;
        input_len = 1;
    } else if (vk == windows.VK_RETURN) {
        input_buffer[0] = 0x0d;
        input_len = 1;
    } else if (vk == windows.VK_UP) {
        input_buffer[0..3].* = "\x1b[A".*;
        input_len = 3;
    } else if (vk == windows.VK_DOWN) {
        input_buffer[0..3].* = "\x1b[B".*;
        input_len = 3;
    } else if (vk == windows.VK_RIGHT) {
        input_buffer[0..3].* = "\x1b[C".*;
        input_len = 3;
    } else if (vk == windows.VK_LEFT) {
        input_buffer[0..3].* = "\x1b[D".*;
        input_len = 3;
    } else if (ascii != 0) {
        input_buffer[0] = ascii;
        input_len = 1;
    } else {
        return null;
    }

    const sequence = input_buffer[0..input_len];
    return Key{
        .type = switch (vk) {
            windows.VK_ESCAPE => .Escape,
            windows.VK_RETURN => .Enter,
            windows.VK_UP => .Up,
            windows.VK_DOWN => .Down,
            windows.VK_RIGHT => .Right,
            windows.VK_LEFT => .Left,
            else => if (ascii != 0) .Char else .Other,
        },
        .sequence = sequence,
    };
}

fn getMouseWindows() !?Mouse {
    const windows = std.os.windows;
    const stdin = windows.GetStdHandle(windows.STD_INPUT_HANDLE) orelse
        return error.NoStdIn;

    var mode: windows.DWORD = 0;
    _ = windows.GetConsoleMode(stdin, &mode);
    try windows.SetConsoleMode(stdin, mode | windows.ENABLE_MOUSE_INPUT);
    defer windows.SetConsoleMode(stdin, mode) catch {};

    var input_records: [1]windows.INPUT_RECORD = undefined;
    var num_read: u32 = 0;

    if (windows.PeekConsoleInputA(stdin, &input_records, 1, &num_read) == 0) {
        return error.PeekFailed;
    }
    if (num_read == 0) return null;

    if (windows.ReadConsoleInputA(stdin, &input_records, 1, &num_read) == 0) {
        return error.ReadFailed;
    }

    const input_event = input_records[0];
    if (input_event.EventType != windows.MOUSE_EVENT) return null;

    const mouse = input_event.Event.MouseEvent;
    const x = mouse.dwMousePosition.X;
    const y = mouse.dwMousePosition.Y;
    const button_state = mouse.dwButtonState;
    const flags = mouse.dwEventFlags;

    var mouse_event: MouseEvent = undefined;
    var button: u8 = 0;
    if (flags & windows.MOUSE_WHEELED != 0) {
        mouse_event = if (@as(i32, @bitCast(mouse.dwButtonState)) > 0)
            .WheelUp
        else
            .WheelDown;
    } else if (flags & windows.MOUSE_MOVED != 0) {
        mouse_event = .Move;
    } else if (button_state & windows.FROM_LEFT_1ST_BUTTON_PRESSED != 0) {
        mouse_event = .Down;
        button = 0;
    } else if (button_state & windows.RIGHTMOST_BUTTON_PRESSED != 0) {
        mouse_event = .Down;
        button = 2;
    } else if (button_state & windows.MIDDLE_BUTTON_PRESSED != 0) {
        mouse_event = .Down;
        button = 1;
    } else {
        mouse_event = .Up;
        button = if (button_state == 0) @as(u8, @truncate(flags)) else 0;
    }

    // Format the sequence directly into input_buffer
    input_len = try std.fmt.bufPrint(
        input_buffer[0..],
        "\x1b[<{};{};{}{}",
        .{ button, x + 1, y + 1, if (mouse_event == .Down) 'M' else 'm' },
    ).len;

    const sequence = input_buffer[0..input_len];
    return Mouse{
        .event = mouse_event,
        .x = x,
        .y = y,
        .button = button,
        .sequence = sequence,
    };
}

// Tests

const testing = std.testing;

test "kitty CSI-u reports char press, repeat and release" {
    const press = parseKittyKey("\x1b[104u").?;
    try testing.expectEqual(KeyType.Char, press.key.type);
    try testing.expectEqual(KeyEvent.Press, press.key.event);
    try testing.expectEqual(@as(u8, 'h'), press.key.sequence[0]);
    try testing.expectEqual(@as(usize, 6), press.consumed);

    const repeat = parseKittyKey("\x1b[104;1:2u").?;
    try testing.expectEqual(KeyEvent.Repeat, repeat.key.event);

    const release = parseKittyKey("\x1b[104;1:3u").?;
    try testing.expectEqual(KeyType.Char, release.key.type);
    try testing.expectEqual(KeyEvent.Release, release.key.event);
    try testing.expectEqual(@as(u8, 'h'), release.key.sequence[0]);
}

test "kitty arrows carry event types and modifiers" {
    const rel = parseKittyKey("\x1b[1;1:3D").?;
    try testing.expectEqual(KeyType.Left, rel.key.type);
    try testing.expectEqual(KeyEvent.Release, rel.key.event);

    const ctrl = parseKittyKey("\x1b[1;5C").?;
    try testing.expectEqual(KeyType.CtrlRight, ctrl.key.type);
    try testing.expectEqual(KeyEvent.Press, ctrl.key.event);

    const up = parseKittyKey("\x1b[1;1:1A").?;
    try testing.expectEqual(KeyType.Up, up.key.type);

    // ALT has no arrow KeyType - it rides the flag, and the arrow stays
    // itself, so a consumer that ignores alt is unaffected
    const alt_up = parseKittyKey("\x1b[1;3A").?;
    try testing.expectEqual(KeyType.Up, alt_up.key.type);
    try testing.expect(alt_up.key.alt);
    try testing.expect(!alt_up.key.ctrl and !alt_up.key.shift);

    const alt_right = parseKittyKey("\x1b[1;3C").?;
    try testing.expectEqual(KeyType.Right, alt_right.key.type);
    try testing.expect(alt_right.key.alt);

    // ... and a bare arrow says so, which is what makes the flag usable
    try testing.expect(!up.key.alt);
    try testing.expect(!ctrl.key.alt and ctrl.key.ctrl);
}

test "kitty F1-F4 CSI forms parse (P/Q/S terminators, F3 as 13~)" {
    const f1 = parseKittyKey("\x1b[1;1:1P").?;
    try testing.expectEqual(KeyType.F1, f1.key.type);
    try testing.expectEqual(KeyEvent.Press, f1.key.event);

    const f2_rel = parseKittyKey("\x1b[1;1:3Q").?;
    try testing.expectEqual(KeyType.F2, f2_rel.key.type);
    try testing.expectEqual(KeyEvent.Release, f2_rel.key.event);

    const f3 = parseKittyKey("\x1b[13~").?;
    try testing.expectEqual(KeyType.F3, f3.key.type);

    const f3_rel = parseKittyKey("\x1b[13;1:3~").?;
    try testing.expectEqual(KeyType.F3, f3_rel.key.type);
    try testing.expectEqual(KeyEvent.Release, f3_rel.key.event);

    const f4 = parseKittyKey("\x1b[1;1:1S").?;
    try testing.expectEqual(KeyType.F4, f4.key.type);

    // xterm legacy tilde codes for F1/F2/F4
    try testing.expectEqual(KeyType.F1, parseKittyKey("\x1b[11~").?.key.type);
    try testing.expectEqual(KeyType.F2, parseKittyKey("\x1b[12~").?.key.type);
    try testing.expectEqual(KeyType.F4, parseKittyKey("\x1b[14~").?.key.type);
}

test "modifier-carrying F-keys surface alt/ctrl/shift flags" {
    // Alt+F9 / Alt+F10 - kitty and xterm both speak CSI num;mods~
    // (mods 3 = 1 + alt)
    const af9 = parseKittyKey("\x1b[20;3~").?;
    try testing.expectEqual(KeyType.F9, af9.key.type);
    try testing.expect(af9.key.alt);
    try testing.expect(!af9.key.ctrl and !af9.key.shift);

    const af10 = parseKittyKey("\x1b[21;3~").?;
    try testing.expectEqual(KeyType.F10, af10.key.type);
    try testing.expect(af10.key.alt);

    // Ctrl+F5 (mods 5 = 1 + ctrl), Shift+F6 (mods 2 = 1 + shift)
    const cf5 = parseKittyKey("\x1b[15;5~").?;
    try testing.expectEqual(KeyType.F5, cf5.key.type);
    try testing.expect(cf5.key.ctrl and !cf5.key.alt);

    const sf6 = parseKittyKey("\x1b[17;2~").?;
    try testing.expectEqual(KeyType.F6, sf6.key.type);
    try testing.expect(sf6.key.shift);

    // the P/Q/S forms carry them too: Alt+F1 = CSI 1;3P
    const af1 = parseKittyKey("\x1b[1;3P").?;
    try testing.expectEqual(KeyType.F1, af1.key.type);
    try testing.expect(af1.key.alt);

    // release events still ride along with the modifier
    const rel = parseKittyKey("\x1b[20;3:3~").?;
    try testing.expectEqual(KeyType.F9, rel.key.type);
    try testing.expect(rel.key.alt);
    try testing.expectEqual(KeyEvent.Release, rel.key.event);

    // bare legacy F9 carries no flags
    const bare = parseKittyKey("\x1b[20;1~").?;
    try testing.expect(!bare.key.alt and !bare.key.ctrl and !bare.key.shift);
}

test "kitty CSI-u carries Shift on plain chars (Shift+SPACE is its own key)" {
    // a bare space: no modifier
    const plain = parseKittyKey("\x1b[32u").?;
    try testing.expectEqual(KeyType.Char, plain.key.type);
    try testing.expectEqualStrings(" ", plain.key.sequence);
    try testing.expect(!plain.key.shift);

    // Shift+SPACE (mods 2 = 1 + shift): the same byte, a different key
    const sh = parseKittyKey("\x1b[32;2u").?;
    try testing.expectEqual(KeyType.Char, sh.key.type);
    try testing.expectEqualStrings(" ", sh.key.sequence);
    try testing.expect(sh.key.shift);

    // release events still ride along
    const rel = parseKittyKey("\x1b[32;2:3u").?;
    try testing.expectEqual(KeyEvent.Release, rel.key.event);
    try testing.expect(rel.key.shift);
}

test "kitty CSI-u Ctrl+letter parses as CtrlChar carrying the letter" {
    // Ctrl+S (mods 5 = 1 + ctrl): sequence is the LETTER, not 0x13
    const s = parseKittyKey("\x1b[115;5u").?;
    try testing.expectEqual(KeyType.CtrlChar, s.key.type);
    try testing.expectEqualStrings("s", s.key.sequence);
    try testing.expectEqual(KeyEvent.Press, s.key.event);

    // uppercase codepoints normalize to lowercase
    const up = parseKittyKey("\x1b[79;5u").?;
    try testing.expectEqual(KeyType.CtrlChar, up.key.type);
    try testing.expectEqualStrings("o", up.key.sequence);

    // release events ride along
    const rel = parseKittyKey("\x1b[110;5:3u").?;
    try testing.expectEqual(KeyType.CtrlChar, rel.key.type);
    try testing.expectEqualStrings("n", rel.key.sequence);
    try testing.expectEqual(KeyEvent.Release, rel.key.event);

    // Ctrl+C keeps its dedicated legacy type
    const cc = parseKittyKey("\x1b[99;5u").?;
    try testing.expectEqual(KeyType.CtrlC, cc.key.type);

    // Ctrl+Alt combos stay Other (alt chords are not claimed)
    const ca = parseKittyKey("\x1b[115;7u").?;
    try testing.expectEqual(KeyType.Other, ca.key.type);
}

test "kitty CSI-u Alt+letter parses as AltChar carrying the letter" {
    // Alt+B (mods 3 = 1 + alt), captured from `kitty +kitten show_key`
    const b = parseKittyKey("\x1b[98;3u").?;
    try testing.expectEqual(KeyType.AltChar, b.key.type);
    try testing.expectEqualStrings("b", b.key.sequence);
    try testing.expectEqual(KeyEvent.Press, b.key.event);
    try testing.expect(!b.key.shift);

    // its release, from the same capture
    const rel = parseKittyKey("\x1b[98;3:3u").?;
    try testing.expectEqual(KeyType.AltChar, rel.key.type);
    try testing.expectEqual(KeyEvent.Release, rel.key.event);

    // Alt+Shift+Q (mods 4 = 1 + shift + alt): the protocol reports the
    // BASE codepoint, so the shift flag is the only thing telling the
    // octave transpose from the semitone one
    const q = parseKittyKey("\x1b[113;4u").?;
    try testing.expectEqual(KeyType.AltChar, q.key.type);
    try testing.expectEqualStrings("q", q.key.sequence);
    try testing.expect(q.key.shift);

    // an unmodified letter is still text
    try testing.expectEqual(KeyType.Char, parseKittyKey("\x1b[98u").?.key.type);
}

test "kitty CSI-u carries modifiers on the named keys (and Insert exists)" {
    // Shift+Backspace used to arrive as a plain Backspace: same type,
    // and nothing left to tell the two row verbs apart
    const bs = parseKittyKey("\x1b[127;2u").?;
    try testing.expectEqual(KeyType.Backspace, bs.key.type);
    try testing.expect(bs.key.shift);
    const plain = parseKittyKey("\x1b[127u").?;
    try testing.expectEqual(KeyType.Backspace, plain.key.type);
    try testing.expect(!plain.key.shift);

    // Insert had no KeyType at all, so CSI 2~ landed on Other
    try testing.expectEqual(KeyType.Insert, parseKittyKey("\x1b[2~").?.key.type);
    const alt_ins = parseKittyKey("\x1b[2;3~").?;
    try testing.expectEqual(KeyType.Insert, alt_ins.key.type);
    try testing.expect(alt_ins.key.alt);
}

test "kitty CSI-u special keys map to legacy key types" {
    try testing.expectEqual(
        KeyType.Escape,
        parseKittyKey("\x1b[27u").?.key.type,
    );
    try testing.expectEqual(
        KeyType.Enter,
        parseKittyKey("\x1b[13u").?.key.type,
    );
    try testing.expectEqual(
        KeyType.CtrlC,
        parseKittyKey("\x1b[99;5u").?.key.type,
    );

    const space = parseKittyKey("\x1b[32u").?;
    try testing.expectEqual(KeyType.Char, space.key.type);
    try testing.expectEqual(@as(u8, ' '), space.key.sequence[0]);
}

test "kitty modifier keys and functional plane map to Other" {
    const shift_press = parseKittyKey("\x1b[57441;1:1u").?;
    try testing.expectEqual(KeyType.Other, shift_press.key.type);

    const tilde = parseKittyKey("\x1b[5;1:3~").?;
    try testing.expectEqual(KeyType.PageUp, tilde.key.type);
    try testing.expectEqual(KeyEvent.Release, tilde.key.event);
}

test "legacy sequences fall through to the legacy parser" {
    try testing.expectEqual(
        @as(?ParsedKitty, null),
        parseKittyKey("\x1b[A"),
    );
    try testing.expectEqual(
        @as(?ParsedKitty, null),
        parseKittyKey("\x1b[<35;1;1M"),
    );
    try testing.expectEqual(
        @as(?ParsedKitty, null),
        parseKittyKey("\x1b[10"),
    );
}

test "detect handshake scanner classifies replies" {
    // kitty terminal: flags report (CSI ? <flags> u) THEN DA
    try testing.expectEqual(
        @as(?KittyReply, .{ .supported = true, .len = 13 }),
        scanKittyReply("\x1b[?60u\x1b[?62;c"),
    );
    // legacy terminal: DA only
    try testing.expectEqual(
        @as(?KittyReply, .{ .supported = false, .len = 10 }),
        scanKittyReply("\x1b[?62;1;6c"),
    );
    // DA not arrived yet -> keep reading
    try testing.expectEqual(
        @as(?KittyReply, null),
        scanKittyReply("\x1b[?60u"),
    );
    // interleaved keystroke before the replies is ignored, one behind
    // them is not part of the reply
    try testing.expectEqual(
        @as(?KittyReply, .{ .supported = true, .len = 9 }),
        scanKittyReply("a\x1b[?1u\x1b[c\x1b[B"),
    );
    // partial trailing CSI -> incomplete
    try testing.expectEqual(
        @as(?KittyReply, null),
        scanKittyReply("\x1b[?1u\x1b[?62"),
    );
}

// -- Queue: bytes in, events out

/// One thing a terminal can send, and the event it stands for.
const Sample = struct { bytes: []const u8, event: []const u8 };

const samples = [_]Sample{
    .{ .bytes = "\x1b[A", .event = "Up" },
    .{ .bytes = "\x1b[B", .event = "Down" },
    .{ .bytes = "\x1b[C", .event = "Right" },
    .{ .bytes = "\x1b[D", .event = "Left" },
    .{ .bytes = "\x1b[H", .event = "Home" },
    .{ .bytes = "\x1b[F", .event = "End" },
    .{ .bytes = "\x1b[Z", .event = "ShiftTab" },
    .{ .bytes = "\x1b[1;5C", .event = "CtrlRight+ctrl" },
    .{ .bytes = "\x1b[1;2A", .event = "ShiftUp+shift" },
    .{ .bytes = "\x1b[1;3B", .event = "Down+alt" },
    .{ .bytes = "\x1b[1;1:3B", .event = "Down:Release" },
    .{ .bytes = "\x1b[2~", .event = "Insert" },
    .{ .bytes = "\x1b[3~", .event = "Delete" },
    .{ .bytes = "\x1b[5~", .event = "PageUp" },
    .{ .bytes = "\x1b[6~", .event = "PageDown" },
    .{ .bytes = "\x1bOP", .event = "F1" },
    .{ .bytes = "\x1bOQ", .event = "F2" },
    .{ .bytes = "\x1bOR", .event = "F3" },
    .{ .bytes = "\x1bOS", .event = "F4" },
    .{ .bytes = "\x1b[15~", .event = "F5" },
    .{ .bytes = "\x1b[24~", .event = "F12" },
    .{ .bytes = "\x1b[20;3~", .event = "F9+alt" },
    .{ .bytes = "\x1b[P", .event = "F1" },
    .{ .bytes = "\x1b[97u", .event = "Char'a'" },
    .{ .bytes = "\x1b[97;1:3u", .event = "Char'a':Release" },
    .{ .bytes = "\x1b[115;5u", .event = "CtrlChar's'" },
    .{ .bytes = "\x1b[27u", .event = "Escape" },
    .{ .bytes = "\x1b[27;1:3u", .event = "Escape:Release" },
    .{ .bytes = "\x1b[<32;10;20M", .event = "mouse Move 9,19 drag0" },
    .{ .bytes = "\x1b[<0;1;1M", .event = "mouse Down 0,0" },
    .{ .bytes = "\x1b[<0;1;1m", .event = "mouse Up 0,0" },
    .{ .bytes = "\x1b[<20;1;1m", .event = "mouse Up 0,0+shift+ctrl" },
    .{ .bytes = "\x1b[<66;1;1M", .event = "mouse Move 0,0 wheel_x-1" },
    .{ .bytes = "\x1b[?62;4c", .event = "Other" }, // a late DA reply
    .{ .bytes = "\x1b[I", .event = "Other" }, // focus report
    .{ .bytes = "a", .event = "Char'a'" },
    .{ .bytes = "O", .event = "Char'O'" },
    .{ .bytes = "[", .event = "Char'['" },
    .{ .bytes = "~", .event = "Char'~'" },
    .{ .bytes = ";", .event = "Char';'" },
    .{ .bytes = "m", .event = "Char'm'" },
    .{ .bytes = "M", .event = "Char'M'" },
    .{ .bytes = "1", .event = "Char'1'" },
    .{ .bytes = "\r", .event = "Enter" },
    .{ .bytes = "\t", .event = "Tab" },
    .{ .bytes = "\x7f", .event = "Backspace" },
    .{ .bytes = "\x03", .event = "CtrlC" },
    .{ .bytes = "\x13", .event = "CtrlChar's'" },
};

/// Writes down events as text, one word each, so that a failing test shows
/// what came out.
const Log = struct {
    text: std.ArrayList(u8) = .empty,

    fn deinit(self: *Log) void {
        self.text.deinit(testing.allocator);
    }

    fn word(self: *Log, comptime fmt: []const u8, args: anytype) !void {
        if (self.text.items.len > 0)
            try self.text.appendSlice(testing.allocator, " | ");
        try self.text.print(testing.allocator, fmt, args);
    }

    fn event(self: *Log, ev: InputEvent) !void {
        switch (ev) {
            .mouse => |m| {
                const gpa = testing.allocator;
                try self.word(
                    "mouse {s} {d},{d}",
                    .{ @tagName(m.event), m.x, m.y },
                );
                if (m.drag)
                    try self.text.print(gpa, " drag{d}", .{m.button})
                else if (m.button != 0)
                    try self.text.print(gpa, " button{d}", .{m.button});
                if (m.wheel_x != 0)
                    try self.text.print(gpa, " wheel_x{d}", .{m.wheel_x});
                if (m.shift) try self.text.appendSlice(gpa, "+shift");
                if (m.alt) try self.text.appendSlice(gpa, "+alt");
                if (m.ctrl) try self.text.appendSlice(gpa, "+ctrl");
            },
            .key => |k| {
                try self.word("{s}", .{@tagName(k.type)});
                const gpa = testing.allocator;
                switch (k.type) {
                    .Char, .CtrlChar, .AltChar => try self.text.print(
                        gpa,
                        "'{s}'",
                        .{k.sequence},
                    ),
                    else => {},
                }
                if (k.shift) try self.text.appendSlice(gpa, "+shift");
                if (k.alt) try self.text.appendSlice(gpa, "+alt");
                if (k.ctrl) try self.text.appendSlice(gpa, "+ctrl");
                if (k.event != .Press)
                    try self.text.print(gpa, ":{s}", .{@tagName(k.event)});
            },
        }
    }

    fn drain(self: *Log, q: *Queue) !void {
        while (q.next()) |ev| try self.event(ev);
    }
};

/// Sends each part as a read of its own, with every complete event taken
/// out in between, and compares what came out.
fn expectEvents(expected: []const u8, parts: []const []const u8) !void {
    var q: Queue = .{};
    var log: Log = .{};
    defer log.deinit();
    for (parts) |part| {
        try testing.expectEqual(part.len, q.push(part, 0));
        try log.drain(&q);
    }
    try testing.expectEqualStrings(expected, log.text.items);
    try testing.expectEqual(q.start, q.end);
}

test "queue: keys that arrive behind unread ones do not replace them" {
    // DUET, one slow frame: a key with two DOWNs behind it in one read,
    // a third DOWN while the app is busy with the first
    var q: Queue = .{};
    var log: Log = .{};
    defer log.deinit();

    _ = q.push("\x1b[97u\x1b[B\x1b[B", 0);
    try log.event(q.next().?);
    _ = q.push("\x1b[B", 10);
    try log.drain(&q);
    try testing.expectEqualStrings(
        "Char'a' | Down | Down | Down",
        log.text.items,
    );
}

test "queue: a parameterless key keeps apart from a ~ key behind it" {
    try expectEvents("Home | PageDown", &.{"\x1b[H\x1b[6~"});
    try expectEvents("Up | Delete | End", &.{"\x1b[A\x1b[3~\x1b[F"});
}

test "queue: typed text is never taken for a mouse fragment" {
    try expectEvents(
        "Char'a' | Char';' | Char'1' | Char'm' | Char'M' | Down",
        &.{"a;1mM\x1b[B"},
    );
    try expectEvents("Char'a' | F1", &.{"a\x1bOP"});
    try expectEvents("Char'a' | Char'O' | Char'k'", &.{"aOk"});
}

test "queue: every pair of keys, in one read and cut at every position" {
    var expected: Log = .{};
    defer expected.deinit();
    var joined: std.ArrayList(u8) = .empty;
    defer joined.deinit(testing.allocator);

    for (samples) |a| for (samples) |b| {
        expected.text.clearRetainingCapacity();
        try expected.word("{s}", .{a.event});
        try expected.word("{s}", .{b.event});
        joined.clearRetainingCapacity();
        try joined.appendSlice(testing.allocator, a.bytes);
        try joined.appendSlice(testing.allocator, b.bytes);

        const all = joined.items;
        for (0..all.len) |cut| try expectEvents(
            expected.text.items,
            &.{ all[0..cut], all[cut..] },
        );
    };
}

test "queue: a mouse report between any two keys" {
    var expected: Log = .{};
    defer expected.deinit();

    for (samples) |a| for (samples) |b| {
        expected.text.clearRetainingCapacity();
        try expected.word("{s}", .{a.event});
        try expected.word("mouse WheelUp 4,6", .{});
        try expected.word("{s}", .{b.event});

        var q: Queue = .{};
        var log: Log = .{};
        defer log.deinit();
        _ = q.push(a.bytes, 0);
        _ = q.push("\x1b[<64;5;7M", 0);
        _ = q.push(b.bytes, 0);
        try log.drain(&q);
        try testing.expectEqualStrings(expected.text.items, log.text.items);
    };
}

test "queue: one long stream, cut at every position" {
    var stream: std.ArrayList(u8) = .empty;
    defer stream.deinit(testing.allocator);
    var expected: Log = .{};
    defer expected.deinit();
    for (samples) |s| {
        try stream.appendSlice(testing.allocator, s.bytes);
        try expected.word("{s}", .{s.event});
    }

    const all = stream.items;
    for (0..all.len) |cut|
        try expectEvents(expected.text.items, &.{ all[0..cut], all[cut..] });

    // and one byte per read
    var q: Queue = .{};
    var log: Log = .{};
    defer log.deinit();
    for (all) |b| {
        _ = q.push(&.{b}, 0);
        try log.drain(&q);
    }
    try testing.expectEqualStrings(expected.text.items, log.text.items);
}

test "queue: noise is cut the same way at every position, and used up" {
    var prng = std.Random.DefaultPrng.init(64);
    const random = prng.random();
    const alphabet = "\x1b\x1b\x1b[[[OO<;:?0159ABMmu~$ \r\x7f\x00\xc3\xff";

    for (0..300) |_| {
        var noise: [40]u8 = undefined;
        for (&noise) |*b|
            b.* = alphabet[random.uintLessThan(usize, alphabet.len)];

        var whole: Log = .{};
        defer whole.deinit();
        var q: Queue = .{};
        _ = q.push(&noise, 0);
        try whole.drain(&q);
        const left = q.end - q.start;

        for (0..noise.len) |cut| {
            var log: Log = .{};
            defer log.deinit();
            var p: Queue = .{};
            _ = p.push(noise[0..cut], 0);
            try log.drain(&p);
            _ = p.push(noise[cut..], 0);
            try log.drain(&p);
            try testing.expectEqualStrings(whole.text.items, log.text.items);
            try testing.expectEqual(left, p.end - p.start);
        }
    }
}

test "queue: a lone ESC arrives once nothing follows it" {
    var q: Queue = .{};
    _ = q.push("\x1b", 100);
    try testing.expectEqual(@as(?InputEvent, null), q.next());
    try testing.expectEqual(@as(?Key, null), q.loneEscape(124, 25));
    try testing.expectEqual(KeyType.Escape, q.loneEscape(125, 25).?.type);
    try testing.expectEqual(@as(?Key, null), q.loneEscape(999, 25));

    // the rest came in time: one key, and no ESC
    _ = q.push("\x1b", 200);
    try testing.expectEqual(@as(?InputEvent, null), q.next());
    _ = q.push("[B", 210);
    try testing.expectEqual(KeyType.Down, q.next().?.key.type);
    try testing.expectEqual(@as(?Key, null), q.loneEscape(999, 25));

    // any other key behind it settles the matter at once
    try expectEvents("Escape | Char'a'", &.{ "\x1b", "a" });
    try expectEvents("Escape | Down", &.{"\x1b\x1b[B"});
}

test "queue: ESC and a typed bracket do not swallow the next key" {
    var q: Queue = .{};
    _ = q.push("\x1b[", 0);
    try testing.expectEqual(@as(?InputEvent, null), q.next());
    try testing.expectEqual(KeyType.Escape, q.loneEscape(25, 25).?.type);
    try testing.expectEqualStrings("[", q.next().?.key.sequence);

    try expectEvents("Escape | Char'[' | Down", &.{"\x1b[\x1b[B"});
    try expectEvents("Escape | Char'O' | Enter", &.{"\x1bO\r"});
}

test "queue: an unfinished sequence waits, and breaks without a trace" {
    var q: Queue = .{};
    _ = q.push("\x1b[1;5", 0);
    try testing.expectEqual(@as(?InputEvent, null), q.next());
    try testing.expectEqual(@as(?Key, null), q.loneEscape(9999, 25));
    _ = q.push("C", 9999);
    try testing.expectEqual(KeyType.CtrlRight, q.next().?.key.type);

    // the end never came: the keys behind it are not touched
    try expectEvents("Down | Char'a'", &.{"\x1b[<35;10\x1b[Ba"});
}

test "queue: a full buffer loses nothing" {
    var q: Queue = .{};
    const key = "\x1b[1;5C"; // 6 bytes: does not divide the buffer size
    const total = q.buf.len * 3 / key.len;

    var sent: usize = 0; // bytes
    var got: usize = 0;
    while (got < total) {
        // as much as fits, then only a few keys are taken out
        while (sent < total * key.len) {
            const at = sent % key.len;
            const n = q.push(key[at..], 0);
            sent += n;
            if (n < key.len - at) break;
        }
        for (0..7) |_| {
            const ev = q.next() orelse break;
            try testing.expectEqual(KeyType.CtrlRight, ev.key.type);
            got += 1;
        }
    }
    try testing.expectEqual(total, got);
    try testing.expectEqual(@as(?InputEvent, null), q.next());
}

test "queue: a sequence without an end does not block the queue" {
    var q: Queue = .{};
    _ = q.push("\x1b[", 0);
    while (q.push("1", 0) == 1) {}
    try testing.expectEqual(@as(?InputEvent, null), q.next());
    try testing.expectEqual(@as(usize, 3), q.push("\x1b[B", 0));
    try testing.expectEqual(KeyType.Down, q.next().?.key.type);
}

test "queue: nextMouse leaves the keys, in order" {
    var q: Queue = .{};
    _ = q.push("a\x1b[<0;3;4M\x1b[B\x1b[<0;3;4mb\x1b[6", 0);

    const down = q.nextMouse().?;
    try testing.expectEqual(MouseEvent.Down, down.event);
    try testing.expectEqual(@as(i32, 2), down.x);
    try testing.expectEqual(@as(i32, 3), down.y);
    try testing.expectEqualStrings("\x1b[<0;3;4M", down.sequence);
    try testing.expectEqual(MouseEvent.Up, q.nextMouse().?.event);
    try testing.expectEqual(@as(?Mouse, null), q.nextMouse());

    _ = q.push("~", 0);
    var log: Log = .{};
    defer log.deinit();
    try log.drain(&q);
    try testing.expectEqualStrings(
        "Char'a' | Down | Char'b' | PageDown",
        log.text.items,
    );
}

test "queue: only the last of several mouse movements in a row" {
    try expectEvents(
        "mouse Move 2,2 | Char'a' | mouse Move 3,3 | mouse Down 3,3",
        &.{"\x1b[<35;1;1M\x1b[<35;2;2M\x1b[<35;3;3Ma" ++
            "\x1b[<35;4;4M\x1b[<0;4;4M"},
    );
    // with a button held, every point of the line counts
    try expectEvents(
        "mouse Move 0,0 drag0 | mouse Move 1,1 drag0 | mouse Move 2,2 drag0",
        &.{"\x1b[<32;1;1M\x1b[<32;2;2M\x1b[<32;3;3M"},
    );
    // the same with modifiers held, also when they change on the way
    try expectEvents(
        "mouse Move 1,1+shift | Char'a' | mouse Move 3,3",
        &.{"\x1b[<39;1;1M\x1b[<39;2;2Ma\x1b[<51;3;3M\x1b[<35;4;4M"},
    );
    try expectEvents(
        "mouse Move 0,0 drag2+ctrl | mouse Move 1,1 drag2+ctrl",
        &.{"\x1b[<50;1;1M\x1b[<50;2;2M"},
    );
    // every step of the wheel counts, sideways too
    try expectEvents(
        "mouse Move 0,0 wheel_x1 | mouse Move 0,0 wheel_x1 | " ++
            "mouse WheelUp 0,0+shift | mouse WheelUp 0,0+shift",
        &.{"\x1b[<67;1;1M\x1b[<67;1;1M\x1b[<68;1;1M\x1b[<68;1;1M"},
    );
    // one whose end is not there yet replaces nothing
    try expectEvents(
        "mouse Move 0,0 | mouse Move 1,1",
        &.{ "\x1b[<35;1;1M\x1b[<35;2", ";2M" },
    );

    var q: Queue = .{};
    _ = q.push("\x1b[<35;1;1M\x1b[<35;2;2Ma\x1b[<35;3;3M", 0);
    try testing.expectEqual(@as(i32, 1), q.nextMouse().?.x);
    try testing.expectEqual(@as(i32, 2), q.nextMouse().?.x);
}

test "mouse: every code, with every modifier" {
    const Case = struct { code: u8, final: u8 = 'M', event: []const u8 };
    const cases = [_]Case{
        .{ .code = 0, .event = "Down 4,6" },
        .{ .code = 1, .event = "Down 4,6 button1" },
        .{ .code = 2, .event = "Down 4,6 button2" },
        .{ .code = 0, .final = 'm', .event = "Up 4,6" },
        .{ .code = 1, .final = 'm', .event = "Up 4,6 button1" },
        .{ .code = 2, .final = 'm', .event = "Up 4,6 button2" },
        .{ .code = 32, .event = "Move 4,6 drag0" },
        .{ .code = 33, .event = "Move 4,6 drag1" },
        .{ .code = 34, .event = "Move 4,6 drag2" },
        .{ .code = 35, .event = "Move 4,6" },
        .{ .code = 64, .event = "WheelUp 4,6" },
        .{ .code = 65, .event = "WheelDown 4,6" },
        .{ .code = 66, .event = "Move 4,6 wheel_x-1" },
        .{ .code = 67, .event = "Move 4,6 wheel_x1" },
        // a button on the side of the mouse is not the left one
        .{ .code = 128, .event = "Move 4,6" },
        .{ .code = 128, .final = 'm', .event = "Move 4,6" },
        .{ .code = 160, .event = "Move 4,6" },
    };
    const mods = [_][]const u8{
        "",      "+shift",      "+alt",      "+shift+alt",
        "+ctrl", "+shift+ctrl", "+alt+ctrl", "+shift+alt+ctrl",
    };

    for (cases) |case| for (mods, 0..) |held, bits| {
        var buf: [64]u8 = undefined;
        const report = try std.fmt.bufPrint(
            &buf,
            "\x1b[<{d};5;7{c}",
            .{ case.code + bits * 4, case.final },
        );
        var expected: Log = .{};
        defer expected.deinit();
        try expected.word("mouse {s}{s}", .{ case.event, held });
        try expectEvents(expected.text.items, &.{report});
    };
}

test "queue: numbers out of range are no event and no crash" {
    try expectEvents(
        "Down | Other | Other",
        &.{"\x1b[<999;1;1M\x1b[<0;99999999999;1M\x1b[<;;M\x1b[B" ++
            "\x1b[4294967295u\x1b[99999999999u"},
    );
}
