# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-embed/src/lib.rs (public API)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Public entry points of rune_embed: the names upstream re-exports from lib.rs.

lib.rs holds no logic: it declares the modules (events, headless, host, json, props, store,
types, view, wasm) and re-exports their items. Mojo has no `pub use`, so this file names the
same items as a list (`public_api_names`) that golden/lib/ diffs against the Rust crate.
The re-exports themselves (`from rune_embed.x import ...`) are added by the parts that own
each module (143.4, 143.6, 143.7) once those files exist; this file imports nothing yet.

Items gated in upstream: the json functions need the `json` feature (default on);
`mount_canvas` and `JsEmbedHost` exist only on wasm32-unknown-unknown (`JsEmbedHost` also
needs the `wasm` feature). Those three are listed separately in `wasm_only_api_names`.
"""


def public_api_names() -> List[String]:
    """Names re-exported with default features on every target, in lib.rs order."""
    var out = List[String]()
    out.append("HeadlessEmbed")
    out.append("EmbedHandle")
    out.append("EmbedOptions")
    out.append("EmbedState")
    out.append("build_app")
    out.append("embed_spec")
    out.append("dispatch_ndjson_line")
    out.append("encode_event_json")
    out.append("encode_events_json")
    out.append("parse_command_json")
    out.append("parse_patch_json")
    out.append("parse_tree_json")
    out.append("NodeProps")
    out.append("PropChange")
    out.append("PropsPatch")
    out.append("TreeStore")
    out.append("ClipMode")
    out.append("ColorSpec")
    out.append("CursorKind")
    out.append("EmbedEvent")
    out.append("HostCommand")
    out.append("InputModeKind")
    out.append("ItemsAlign")
    out.append("Justify")
    out.append("Limits")
    out.append("NodeId")
    out.append("NodeKind")
    out.append("Patch")
    out.append("PatchError")
    out.append("RoleKind")
    out.append("ScrollMode")
    out.append("TextAlign")
    out.append("TreeOp")
    out.append("TreeSpec")
    out.append("embed_view")
    return out^


def wasm_only_api_names() -> List[String]:
    """Names re-exported only on wasm32-unknown-unknown (JsEmbedHost also needs feature `wasm`)."""
    var out = List[String]()
    out.append("mount_canvas")
    out.append("JsEmbedHost")
    return out^
