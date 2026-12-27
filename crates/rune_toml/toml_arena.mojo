# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-toml/src/arena.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Arena-backed parse tree tracking explicit TOML v1.0 table and array kinds.

Arena errors are raised as TomlError.synthetic(kind); the parser re-anchors them to a source offset."""

from rune_toml.toml_error import TomlError, TomlErrorKind
from rune_toml.toml_value import Value


enum TableKind(Copyable, ImplicitlyCopyable, Equatable):
    case Root
    case Super
    case Explicit
    case Dotted
    case Inline


enum NodeKind(Copyable, ImplicitlyCopyable, Equatable):
    case Scalar
    case StaticArray
    case ArrayOfTables
    case Table


struct Node(Copyable):
    var kind: NodeKind
    var value: Value
    var items: List[Int]
    var table_kind: TableKind
    var depth: Int
    var in_aot: Bool
    var keys: List[String]

    def __init__(out self, kind: NodeKind):
        self.kind = kind
        self.value = Value()
        self.items = List[Int]()
        self.table_kind = TableKind.Explicit
        self.depth = 0
        self.in_aot = False
        self.keys = List[String]()


struct Arena(Copyable):
    var nodes: List[Node]
    var pending_dotted: List[Int]
    var max_depth: Int

    def __init__(out self, max_depth: Int):
        self.nodes = List[Node]()
        var root = Node(NodeKind.Table)
        root.table_kind = TableKind.Root
        self.nodes.append(root^)
        self.pending_dotted = List[Int]()
        self.max_depth = max_depth

    def pending_mark(self) -> Int:
        return len(self.pending_dotted)

    def check_child_depth(self, parent_depth: Int) raises TomlError -> Int:
        var nxt = parent_depth + 1
        if nxt > self.max_depth:
            raise TomlError.synthetic(TomlErrorKind.MaxDepthExceeded)
        return nxt

    def push_scalar(mut self, var value: Value) -> Int:
        var idx = len(self.nodes)
        var n = Node(NodeKind.Scalar)
        n.value = value^
        self.nodes.append(n^)
        return idx

    def push_static_array(mut self) -> Int:
        var idx = len(self.nodes)
        self.nodes.append(Node(NodeKind.StaticArray))
        return idx

    def array_push(mut self, arr_idx: Int, item: Int):
        self.nodes[arr_idx].items.append(item)

    def push_table(mut self, kind: TableKind, depth: Int, in_aot: Bool) -> Int:
        var idx = len(self.nodes)
        var n = Node(NodeKind.Table)
        n.table_kind = kind
        n.depth = depth
        n.in_aot = in_aot
        self.nodes.append(n^)
        return idx

    def table_depth(self, idx: Int) -> Int:
        return self.nodes[idx].depth

    def table_in_aot(self, idx: Int) -> Bool:
        return self.nodes[idx].in_aot

    def table_get(self, idx: Int, key: String) -> Int:
        """Child node index or -1."""
        ref n = self.nodes[idx]
        for i in range(len(n.keys)):
            if n.keys[i] == key:
                return n.items[i]
        return -1

    def table_insert(mut self, idx: Int, key: String, value: Int):
        self.nodes[idx].keys.append(key)
        self.nodes[idx].items.append(value)

    def seal_pending(mut self, base: Int, target: TableKind):
        for k in range(base, len(self.pending_dotted)):
            var node_idx = self.pending_dotted[k]
            if self.nodes[node_idx].kind == NodeKind.Table:
                self.nodes[node_idx].table_kind = target
        self.pending_dotted.shrink(base)

    def open_header(mut self, keys: List[String], is_aot: Bool) raises TomlError -> Tuple[Int, Bool]:
        """Traverses or creates the target table for a [table] or [[array_of_tables]] header."""
        var cur = 0
        var in_aot = False
        if len(keys) == 0:
            raise TomlError.synthetic(TomlErrorKind.ExpectedKey)
        for k in range(len(keys) - 1):
            var r = self.step_header_parent(cur, in_aot, keys[k])
            cur = r[0]
            in_aot = r[1]
        var last = keys[len(keys) - 1]
        if is_aot:
            cur = self.step_header_aot(cur, last)
            in_aot = True
        else:
            var r2 = self.step_header_table(cur, in_aot, last)
            cur = r2[0]
            in_aot = r2[1]
        return (cur, in_aot)

    def step_header_parent(mut self, cur: Int, in_aot: Bool, seg: String) raises TomlError -> Tuple[Int, Bool]:
        var node_idx = self.table_get(cur, seg)
        if node_idx < 0:
            var depth = self.check_child_depth(self.table_depth(cur))
            var child = self.push_table(TableKind.Super, depth, in_aot)
            self.table_insert(cur, seg, child)
            return (child, in_aot)
        var k = self.nodes[node_idx].kind
        if k == NodeKind.Table:
            if self.nodes[node_idx].table_kind == TableKind.Inline:
                raise TomlError.synthetic(TomlErrorKind.ImmutableInlineTable)
            return (node_idx, self.nodes[node_idx].in_aot)
        if k == NodeKind.ArrayOfTables:
            var last_elem = self.nodes[node_idx].items[len(self.nodes[node_idx].items) - 1]
            return (last_elem, True)
        raise TomlError.synthetic(TomlErrorKind.RedefinedTable)

    def step_header_aot(mut self, cur: Int, seg: String) raises TomlError -> Int:
        var depth = self.check_child_depth(self.table_depth(cur))
        var node_idx = self.table_get(cur, seg)
        if node_idx < 0:
            var elem = self.push_table(TableKind.Explicit, depth, True)
            var arr = len(self.nodes)
            var an = Node(NodeKind.ArrayOfTables)
            an.items.append(elem)
            self.nodes.append(an^)
            self.table_insert(cur, seg, arr)
            return elem
        if self.nodes[node_idx].kind != NodeKind.ArrayOfTables:
            raise TomlError.synthetic(TomlErrorKind.RedefinedTable)
        var elem2 = self.push_table(TableKind.Explicit, depth, True)
        self.array_push(node_idx, elem2)
        return elem2

    def step_header_table(mut self, cur: Int, in_aot: Bool, seg: String) raises TomlError -> Tuple[Int, Bool]:
        var node_idx = self.table_get(cur, seg)
        if node_idx < 0:
            var depth = self.check_child_depth(self.table_depth(cur))
            var child = self.push_table(TableKind.Explicit, depth, in_aot)
            self.table_insert(cur, seg, child)
            return (child, in_aot)
        if self.nodes[node_idx].kind != NodeKind.Table:
            raise TomlError.synthetic(TomlErrorKind.RedefinedTable)
        var tk = self.nodes[node_idx].table_kind
        if tk == TableKind.Super:
            self.nodes[node_idx].table_kind = TableKind.Explicit
            return (node_idx, self.nodes[node_idx].in_aot)
        if tk == TableKind.Inline:
            raise TomlError.synthetic(TomlErrorKind.ImmutableInlineTable)
        raise TomlError.synthetic(TomlErrorKind.DuplicateTable)

    def resolve_dotted_target(mut self, start_table: Int, keys: List[String]) raises TomlError -> Tuple[Int, Int]:
        """Resolves intermediate segments of a dotted key and verifies the leaf key is absent.
        Returns (target_table_idx, target_depth)."""
        var cur = start_table
        if len(keys) == 0:
            raise TomlError.synthetic(TomlErrorKind.ExpectedKey)
        for k in range(len(keys) - 1):
            var key = keys[k]
            var parent_in_aot = self.table_in_aot(cur)
            var node_idx = self.table_get(cur, key)
            if node_idx < 0:
                var depth = self.check_child_depth(self.table_depth(cur))
                var child = self.push_table(TableKind.Dotted, depth, parent_in_aot)
                self.pending_dotted.append(child)
                self.table_insert(cur, key, child)
                cur = child
            elif self.nodes[node_idx].kind == NodeKind.Table:
                var tk = self.nodes[node_idx].table_kind
                if tk == TableKind.Dotted:
                    cur = node_idx
                elif tk == TableKind.Super:
                    self.nodes[node_idx].table_kind = TableKind.Dotted
                    self.pending_dotted.append(node_idx)
                    cur = node_idx
                elif tk == TableKind.Inline:
                    raise TomlError.synthetic(TomlErrorKind.ImmutableInlineTable)
                else:
                    raise TomlError.synthetic(TomlErrorKind.DuplicateKey)
            else:
                raise TomlError.synthetic(TomlErrorKind.DuplicateKey)
        if self.table_get(cur, keys[len(keys) - 1]) >= 0:
            raise TomlError.synthetic(TomlErrorKind.DuplicateKey)
        return (cur, self.table_depth(cur))

    def build(mut self, idx: Int) -> Value:
        """Materializes node idx into an owned Value (recursive; depth bounded by max_depth)."""
        var kind = self.nodes[idx].kind
        if kind == NodeKind.Scalar:
            return self.nodes[idx].value.copy()
        var children = self.nodes[idx].items.copy()
        var out = List[Value](capacity=len(children))
        for c in children:
            out.append(self.build(c))
        if kind == NodeKind.Table:
            return Value.table(self.nodes[idx].keys.copy(), out^)
        return Value.array(out^)

    def into_value(mut self) -> Value:
        return self.build(0)
