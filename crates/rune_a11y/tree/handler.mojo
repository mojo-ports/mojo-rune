# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-a11y/src/tree.rs
# (`BridgeChangeHandler` and `NoopChangeHandler`, lines 42-70 of the upstream file).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Change callbacks for the accessibility tree (part 84.3, A1).

`BridgeChangeHandler` is a Mojo trait, used only as a generic parameter (`[H: BridgeChangeHandler]`).
Rust `&mut dyn` and `impl FnMut` callbacks are not used here (no trait objects, no closures).
"""
from std.collections import Optional

from rune_a11y.tree.node_ref import NodeRef
from rune_a11y.tree.store import ChangeFlags


trait BridgeChangeHandler:
    """Called during an update with the nodes added, updated, removed, and the focus moved."""

    def node_added(mut self, node: NodeRef):
        ...

    def node_updated(mut self, old_node: NodeRef, new_node: NodeRef, flags: ChangeFlags):
        ...

    def focus_moved(mut self, old_node: Optional[NodeRef], new_node: Optional[NodeRef]):
        ...

    def node_removed(mut self, node: NodeRef):
        ...


struct NoopChangeHandler(BridgeChangeHandler, Copyable, Defaultable, ImplicitlyCopyable, Movable):
    """No-op handler for headless snapshots and inactive adapters."""

    def __init__(out self):
        pass

    def node_added(mut self, node: NodeRef):
        pass

    def node_updated(mut self, old_node: NodeRef, new_node: NodeRef, flags: ChangeFlags):
        pass

    def focus_moved(mut self, old_node: Optional[NodeRef], new_node: Optional[NodeRef]):
        pass

    def node_removed(mut self, node: NodeRef):
        pass
