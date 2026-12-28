# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-embed/src/types.rs (TreeSpec,
# TreeOp, Patch, HostCommand) and crates/rune-embed/src/events.rs (EmbedEvent queue)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tree snapshots and patches that carry NodeProps, host commands, embed events and the queue.

Layout note: these types sit in this file, not in types.mojo, because they hold NodeProps and
PropsPatch (props.mojo imports types.mojo, so types.mojo cannot import props.mojo back).

Rust enums with data are structs with a kind tag. Only the fields named by the kind are
meaningful. Not ported:
- TreeSpec's iterative Drop (it avoids stack overflow on deep trees); Mojo List drop is
  handled by the runtime, and the store part (143.6) bounds depth with Limits.max_depth.
- events.rs callbacks (`set_callback`, `set_local_callback`, wasm32 thread-local maps): Mojo 1.3
  has no closures, threads or Mutex here, so EventQueue is single-threaded and buffers only.
  The re-entrancy path (buffer when a callback is already running) therefore never occurs.
"""
from std.collections import Optional
from rune_embed.types import NodeId, NodeKind
from rune_embed.props import NodeProps, PropsPatch, Quad4


struct TreeSpec(Copyable, Movable):
    """Recursive full-tree snapshot used for initial mounts or full-tree replacement."""

    var id: NodeId
    var kind: NodeKind
    var key: Optional[String]
    var props: NodeProps
    var children: List[TreeSpec]

    def __init__(out self, id: NodeId, kind: NodeKind):
        self.id = id
        self.kind = kind
        self.key = None
        self.props = NodeProps()
        self.children = List[TreeSpec]()

    def with_key(var self, key: String) -> TreeSpec:
        self.key = Optional[String](key)
        return self^

    def with_props(var self, var props: NodeProps) -> TreeSpec:
        self.props = props^
        return self^

    def add_child(mut self, var child: TreeSpec):
        self.children.append(child^)


enum TreeOpKind(Copyable, ImplicitlyCopyable):
    case Clear
    case SetRoot
    case Create
    case SetKey
    case SetProps
    case PatchProps
    case SetText
    case SetValue
    case SetChildren
    case InsertChild
    case RemoveChild
    case MoveChild
    case Remove
    case WantRects
    case Focus
    case Blur
    case ScrollTo
    case ScrollIntoView


@fieldwise_init
struct Selection(Copyable, ImplicitlyCopyable, Equatable):
    """Rust `[usize; 2]` anchor/focus pair."""

    var anchor: Int
    var focus: Int

    def __eq__(self, other: Self) -> Bool:
        return self.anchor == other.anchor and self.focus == other.focus


struct TreeOp(Copyable, Movable):
    """One flat-ID mutation. Fields used by each kind:
    Clear: none. SetRoot: root. Create: id, node_kind, key, props. SetKey: id, key.
    SetProps: id, props. PatchProps: id, patch. SetText: id, text. SetValue: id, value,
    ack_seq, selection. SetChildren: parent, children. InsertChild: parent, child, index.
    RemoveChild: parent, child. MoveChild: parent, child, index_at. Remove: id, recursive.
    WantRects: ids. Focus: id, ring. Blur: none. ScrollTo: id, x, y, instant.
    ScrollIntoView: id."""

    var kind: TreeOpKind
    var id: NodeId
    var parent: NodeId
    var child: NodeId
    var root: Optional[NodeId]
    var node_kind: NodeKind
    var key: Optional[String]
    var props: NodeProps
    var patch: PropsPatch
    var text: String
    var value: String
    var ack_seq: Optional[UInt64]
    var selection: Optional[Selection]
    var children: List[NodeId]
    var index: Optional[Int]
    var index_at: Int
    var recursive: Bool
    var ids: List[NodeId]
    var ring: Bool
    var x: Float32
    var y: Float32
    var instant: Bool

    def __init__(out self, kind: TreeOpKind):
        self.kind = kind
        self.id = NodeId(0)
        self.parent = NodeId(0)
        self.child = NodeId(0)
        self.root = None
        self.node_kind = NodeKind.Box
        self.key = None
        self.props = NodeProps()
        self.patch = PropsPatch()
        self.text = String("")
        self.value = String("")
        self.ack_seq = None
        self.selection = None
        self.children = List[NodeId]()
        self.index = None
        self.index_at = 0
        self.recursive = False
        self.ids = List[NodeId]()
        self.ring = False
        self.x = 0.0
        self.y = 0.0
        self.instant = False


struct Patch(Copyable, Movable):
    """Ordered batch of incremental TreeOp mutations."""

    var ops: List[TreeOp]

    def __init__(out self):
        self.ops = List[TreeOp]()

    def push(mut self, var op: TreeOp):
        self.ops.append(op^)

    def is_empty(self) -> Bool:
        return len(self.ops) == 0


enum HostCommandKind(Copyable, ImplicitlyCopyable):
    case ReplaceTree
    case Patch
    case WantRects
    case Focus
    case Blur
    case ScrollTo
    case ScrollIntoView
    case Unmount


struct HostCommand(Copyable, Movable):
    """Wire command envelope shared by the wasm and desktop hosts. Fields used by kind:
    ReplaceTree: tree. Patch: ops. WantRects: ids. Focus: id, ring. ScrollTo: id, x, y,
    instant. ScrollIntoView: id. Blur and Unmount: none."""

    var kind: HostCommandKind
    var tree: Optional[TreeSpec]
    var ops: List[TreeOp]
    var ids: List[NodeId]
    var id: NodeId
    var ring: Bool
    var x: Float32
    var y: Float32
    var instant: Bool

    def __init__(out self, kind: HostCommandKind):
        self.kind = kind
        self.tree = None
        self.ops = List[TreeOp]()
        self.ids = List[NodeId]()
        self.id = NodeId(0)
        self.ring = False
        self.x = 0.0
        self.y = 0.0
        self.instant = False


enum EmbedEventKind(Copyable, ImplicitlyCopyable):
    case Press
    case DoublePress
    case Input
    case Submit
    case Focus
    case Hover
    case LayoutRect
    case Error
    case Unmounted


struct EmbedEvent(Copyable, Movable):
    """Event from the Rune side back to the driving runtime. Fields used by kind: id and key
    for the node kinds; value, seq, anchor, focus for Input; value, seq for Submit; flag is
    `focused` (Focus) or `hovered` (Hover); rect and scale for LayoutRect; message for Error."""

    var kind: EmbedEventKind
    var id: NodeId
    var key: Optional[String]
    var value: String
    var seq: UInt64
    var anchor: Int
    var focus: Int
    var flag: Bool
    var rect: Quad4
    var scale: Float32
    var message: String

    def __init__(out self, kind: EmbedEventKind):
        self.kind = kind
        self.id = NodeId(0)
        self.key = None
        self.value = String("")
        self.seq = 0
        self.anchor = 0
        self.focus = 0
        self.flag = False
        self.rect = Quad4(0.0, 0.0, 0.0, 0.0)
        self.scale = 0.0
        self.message = String("")


struct EventQueue(Movable):
    """Bounded FIFO of EmbedEvent. When full, the oldest event is dropped and `dropped` counts
    it; a capacity of 0 drops every event. Single-threaded (see module note)."""

    var max_events: Int
    var buffered: List[EmbedEvent]
    var dropped: UInt64

    def __init__(out self, max_events: Int):
        self.max_events = max_events
        self.buffered = List[EmbedEvent]()
        self.dropped = 0

    def push(mut self, var event: EmbedEvent):
        if self.max_events == 0:
            self.dropped += 1
            return
        if len(self.buffered) >= self.max_events:
            _ = self.buffered.pop(0)
            self.dropped += 1
        self.buffered.append(event^)

    def drain(mut self) -> List[EmbedEvent]:
        var out = List[EmbedEvent]()
        for e in self.buffered:
            out.append(e.copy())
        self.buffered = List[EmbedEvent]()
        return out^

    def dropped_count(self) -> UInt64:
        return self.dropped
