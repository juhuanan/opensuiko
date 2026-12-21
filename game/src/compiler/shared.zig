//! Shared pure-Zig compiler utilities (disc reading, LZSS codecs, PNG/WAV/ZON writers, PS1 color/text helpers)
//! imported by platform/edition sub-compilers (`pc/`, `psp/`, `saturn/`, `s2/`).
pub const audio = @import("audio.zig");
pub const avi_frames = @import("avi_frames.zig");
pub const catalog = @import("catalog.zig");
pub const cli_paths = @import("cli_paths.zig");
pub const defeat = @import("defeat.zig");
pub const disc = @import("disc.zig");
pub const identity = @import("identity.zig");
pub const japanese_text = @import("japanese_text.zig");
pub const lzss = @import("lzss.zig");
pub const ps1_color = @import("ps1_color.zig");
pub const ps1_reader = @import("ps1_reader.zig");
pub const ps1_release = @import("ps1_release.zig");
pub const rgba_png = @import("rgba_png.zig");
pub const s2_lzss = @import("s2_lzss.zig");
pub const str_package = @import("str_package.zig");
pub const ui_pixels = @import("ui_pixels.zig");
pub const zon_fmt = @import("zon_fmt.zig");
