//! movy - Terminal graphics rendering, animation, and effects engine.
//!
//! This library transforms terminals into graphical canvases using ANSI
//! half-blocks for double vertical resolution. Supports sprite rendering,
//! alpha blending, z-index layering, and programmable rendering pipelines.

const std = @import("std");

pub const movy = @This();

pub const Version = "0.0.0";

// Top-level re-exports for convenience
pub const Sprite = @import("graphic/Sprite.zig").Sprite;
pub const SpritePool = @import("graphic/SpritePool.zig").SpritePool;
pub const BlockLine = @import("graphic/BlockLine.zig").BlockLine;
pub const RenderSurface = @import("core/RenderSurface.zig").RenderSurface;
pub const GlyphLayer = @import("core/GlyphLayer.zig").GlyphLayer;

// Core submodules - foundational elements for movy
pub const core = @import("core/core.zig");

// Utility submodules - supporting functionality
pub const utils = @import("utils/utils.zig");

// Rendering submodules - tools for composing terminal visuals
pub const render = @import("render/render.zig");

// Float framebuffer with persistent glow/bloom + CRT post-fx - the neon-look
// layer for 60fps terminal apps/games. Pairs with `color.V3`.
pub const Frame = @import("render/Frame.zig").Frame;

// Animation submodules - tools for animations and transitions
pub const animation = @import("animation/animation.zig");

// Graphics submodules - non-UI renderable components for visuals
pub const graphic = @import("graphic/graphic.zig");

// Display surface-top-level rendering canvas, and output to terminal
pub const Screen = @import("screen/Screen.zig").Screen;

// Dirty-row terminal output with optional writer thread - a faster
// drop-in for Screen.output() (essential under tmux / ssh)
pub const DiffOutput = @import("screen/DiffOutput.zig").DiffOutput;

// A movy program records itself: rasterizes the terminal image (pixels, text,
// glyphs) with a baked font into numbered PNGs for tools/makevideo.sh
pub const VideoExport = @import("export/VideoExport.zig").VideoExport;
pub const video_export = @import("export/VideoExport.zig");

// Top level utility submodules - supporting functionality
pub const color = @import("core/colors.zig");
pub const input = @import("input/input.zig");
pub const terminal = @import("terminal/terminal.zig");

// UI submodules (experimental)
pub const ui = @import("ui/ui.zig");

// Test references - pull in tests from individual modules
test {
    _ = @import("core/RenderSurface.zig");
    _ = @import("core/GlyphLayer.zig");
    _ = @import("screen/DiffOutput.zig");
    _ = @import("render/Frame.zig");
    _ = @import("export/VideoExport.zig");
    _ = @import("graphic/Sprite.zig");
    _ = @import("animation/IndexAnimator.zig");
    _ = @import("render/RenderEngine.zig");
    _ = @import("input/input.zig");
    _ = @import("ui/core/StyledTextBuffer.zig");
}
