//! Little-endian binary readers shared across native PS1 compilers.
const std = @import("std");

pub fn readInt(comptime T: type, data: []const u8, offset: usize) error{SourceShort}!T {
    const size = @sizeOf(T);
    if (offset > data.len or size > data.len - offset) return error.SourceShort;
    return std.mem.readInt(T, data[offset..][0..size], .little);
}

pub fn readU16(data: []const u8, offset: usize) error{SourceShort}!u16 {
    return readInt(u16, data, offset);
}

pub fn readI16(data: []const u8, offset: usize) error{SourceShort}!i16 {
    return readInt(i16, data, offset);
}

pub fn readU32(data: []const u8, offset: usize) error{SourceShort}!u32 {
    return readInt(u32, data, offset);
}

pub fn readI32(data: []const u8, offset: usize) error{SourceShort}!i32 {
    return readInt(i32, data, offset);
}

pub fn u16Le(data: []const u8, offset: usize) u16 {
    return std.mem.readInt(u16, data[offset..][0..2], .little);
}

pub fn i16Le(data: []const u8, offset: usize) i16 {
    return std.mem.readInt(i16, data[offset..][0..2], .little);
}

pub fn u32Le(data: []const u8, offset: usize) u32 {
    return std.mem.readInt(u32, data[offset..][0..4], .little);
}

pub fn i32Le(data: []const u8, offset: usize) i32 {
    return std.mem.readInt(i32, data[offset..][0..4], .little);
}
