//! Embedded data and digests for world travel, admission, and field layers.

pub const navigation = struct {
    pub const scripted_routes = @import("travel/scripted_routes.zig");
    pub const route_zon = @embedFile("travel/route_edges.zon");
    pub const boat_zon = @embedFile("travel/water.zon");
    pub const layers_zon = @embedFile("travel/field_layers.zon");
    pub const route_sha256 = "07fe67e076e0d2488cc973b2381b5c945b2dfcd15caeda3ea084d75a12062e3e";
    pub const boat_sha256 = "fcb68f493bd7d4c205a3ca1294751081d10aba37578ab9453872bf7899544c72";
};

pub const teleport = struct {
    pub const viki_zon = @embedFile("travel/viki.zon");
    pub const mirror_zon = @embedFile("travel/mirror.zon");
};

pub const ground_geometry = struct {
    pub const zon = @embedFile("travel/ground_geometry.zon");
};

pub const populations = struct {
    pub const zon = @embedFile("travel/populations.zon");
};

pub const admission = struct {
    pub const event_admission_zon = @embedFile("travel/event_admission.zon");
    pub const conformance_zon = @embedFile("travel/admission_conformance.zon");
    pub const event_admission_file_sha256 = "4588d1d8c9c7ab38db609592d2ce33a7dd185f7dfcc263ada510408d030bd10e";
    pub const event_admission_canonical_sha256 = "42b7927293fe47263082fa9aaa0ee831a96110cc33ccba30d43ff4e4a617a4a3";
    pub const conformance_file_sha256 = "a08f6439e21aa09b4531bffad25d928b01a0dfc79f80a7058b2705dc4801bd36";
    pub const conformance_canonical_sha256 = "243f60cd51f541b3b785f1aadcb9419d9cfa958f6afeb8c2465127c65591998d";
    pub const version = "event-admission.1";
};

pub const field_layers = struct {
    pub const zon = navigation.layers_zon;
};
