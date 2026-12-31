# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-a11y/src/filter.rs (the
# `FilterResult` enum only). Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Filter outcome for exposing a node in a platform accessibility tree (part 84.3, A2).

Only the `FilterResult` enum is ported here. `common_filter`, `is_clipped_by_scroll_parent`,
`visible_clip_rect` and the Windows-only bare-group rule need `NodeRef` queries that
`tree/node_ref.mojo` does not have yet (inherited `is_hidden`, `is_focused`, `bounding_box`,
`clips_children`, `filtered_parent`, `is_graft`). They are not ported in this step.
"""


enum FilterResult(Copyable, ImplicitlyCopyable, Equatable):
    case Include
    case ExcludeNode
    case ExcludeSubtree
