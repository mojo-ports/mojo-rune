# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/tx/hover.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# `HoverSnapshot`: what the pointer hovers when a transaction runs.
#
# Not ported yet: `Tx.is_hovered`, `path_matches_within` and `innermost_key` need
# `runtime::element_path::decode_key_segment` and `flight::selects`/`selects_under`, which are not in
# Mojo yet. `Tx.defer_hover_enter` needs `TxCold`.
"""`HoverSnapshot`: the innermost hovered key, the hovered tree paths and any hovered link."""


struct HoverSnapshot(Copyable, Equatable, Defaultable):
    """Snapshot of the pointer's hover state, shared by handlers in the same frame.

    `has_key` is False where Rust has `key: None`. `link_path` and `link_id` are set together
    when the pointer sits on an inline link (`link` in Rust), and empty otherwise.
    """

    var has_key: Bool
    var key: String
    var paths: List[String]
    var has_link: Bool
    var link_path: String
    var link_id: String

    def __init__(out self):
        self.has_key = False
        self.key = ""
        self.paths = List[String]()
        self.has_link = False
        self.link_path = ""
        self.link_id = ""

    def __eq__(self, other: HoverSnapshot) -> Bool:
        if self.has_key != other.has_key or self.key != other.key:
            return False
        if self.has_link != other.has_link or self.link_path != other.link_path or self.link_id != other.link_id:
            return False
        if len(self.paths) != len(other.paths):
            return False
        for i in range(len(self.paths)):
            if self.paths[i] != other.paths[i]:
                return False
        return True
