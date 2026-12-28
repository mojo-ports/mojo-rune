// Golden printer for rune-embed lib.rs: the names lib.rs re-exports with default features.
// Compiling this file checks that every name exists; the printed list is diffed against
// lib.mojo public_api_names() and wasm_only_api_names() by golden/lib/diff.sh.
#![allow(unused_imports)]
use rune_embed::{
    ClipMode, ColorSpec, CursorKind, EmbedEvent, EmbedHandle, EmbedOptions, EmbedState,
    HeadlessEmbed, HostCommand, InputModeKind, ItemsAlign, Justify, Limits, NodeId, NodeKind,
    NodeProps, Patch, PatchError, PropChange, PropsPatch, RoleKind, ScrollMode, TextAlign,
    TreeOp, TreeSpec, TreeStore, build_app, dispatch_ndjson_line, embed_spec, embed_view,
    encode_event_json, encode_events_json, parse_command_json, parse_patch_json, parse_tree_json,
};

fn main() {
    let names = [
        "HeadlessEmbed", "EmbedHandle", "EmbedOptions", "EmbedState", "build_app", "embed_spec",
        "dispatch_ndjson_line", "encode_event_json", "encode_events_json", "parse_command_json",
        "parse_patch_json", "parse_tree_json", "NodeProps", "PropChange", "PropsPatch",
        "TreeStore", "ClipMode", "ColorSpec", "CursorKind", "EmbedEvent", "HostCommand",
        "InputModeKind", "ItemsAlign", "Justify", "Limits", "NodeId", "NodeKind", "Patch",
        "PatchError", "RoleKind", "ScrollMode", "TextAlign", "TreeOp", "TreeSpec", "embed_view",
    ];
    for n in names {
        println!("{n}");
    }
}
