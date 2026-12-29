# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/tracked/deps.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Explicit-state port of pull-validated dependency edges.

Rust stores weak trait-object references to Selector nodes. Mojo 1.3 has no weak trait objects, so
RecordedDep holds only an id/revision pair and the caller-owned DepStore holds live selector state.
Dropping a selector marks its store entry dead; RecordedDep never owns or keeps that entry alive.
The later Selector port updates DepStore as it validates nodes. `holds` checks the latest published
revision and never invokes user code; the Selector owner must pull first when the store says a node
needs validation, then publish the revision and verification epoch. IDs must remain unique for a
selector's lifetime so a stale recorded id cannot alias a new selector.
"""


comptime MAX_INLINE_DEPTH: Int = 64


union InlineRev(Copyable):
    case Rev(UInt64)
    case Empty()
    case NeedsPull()


enum InlineHold(Copyable, ImplicitlyCopyable, Equatable):
    case Holds
    case Missed
    case NeedsPull


union DepsCheck(Copyable):
    case Hold()
    case Missed(UInt64, UInt64)
    case NeedsPull()


struct DepState(Copyable, ImplicitlyCopyable):
    var id: UInt64
    var alive: Bool
    var has_revision: Bool
    var revision: UInt64
    var computed: Bool
    var needs_pull: Bool
    var verified_local: UInt64
    var verified_global: UInt64

    def __init__(out self, id: UInt64):
        self.id = id
        self.alive = True
        self.has_revision = False
        self.revision = 0
        self.computed = False
        self.needs_pull = False
        self.verified_local = 0
        self.verified_global = 0


struct DepEdge(Copyable, ImplicitlyCopyable):
    var owner_id: UInt64
    var dependency_id: UInt64
    var revision: UInt64

    def __init__(out self, owner_id: UInt64, dependency_id: UInt64, revision: UInt64):
        self.owner_id = owner_id
        self.dependency_id = dependency_id
        self.revision = revision


struct DepStore(Movable):
    """Single-threaded selector metadata; values are updated by the Selector owner."""

    var entries: List[DepState]
    var edges: List[DepEdge]

    def __init__(out self):
        self.entries = List[DepState]()
        self.edges = List[DepEdge]()

    def _index(self, id: UInt64) -> Int:
        for i in range(len(self.entries)):
            if self.entries[i].id == id:
                return i
        return -1

    def register(mut self, id: UInt64, revision: UInt64):
        """Adds or refreshes a live selector node at its current output revision."""
        var i = self._index(id)
        if i < 0:
            var node = DepState(id)
            node.has_revision = True
            node.revision = revision
            self.entries.append(node)
        else:
            var node = self.entries[i]
            node.alive = True
            node.has_revision = True
            node.revision = revision
            node.needs_pull = False
            node.verified_local = 0
            node.verified_global = 0
            self.entries[i] = node

    def set_revision(mut self, id: UInt64, revision: UInt64):
        """Publishes a validated output revision and invalidates its old epoch stamp."""
        self.register(id, revision)

    def set_dependencies(mut self, id: UInt64, dependencies: List[Tuple[UInt64, UInt64]]):
        """Replaces a computed selector's first-read ordered `(id, revision)` edges."""
        var unique = List[Tuple[UInt64, UInt64]]()
        for dep in dependencies:
            var found = -1
            for i in range(len(unique)):
                if unique[i][0] == dep[0]:
                    found = i
                    break
            if found < 0:
                unique.append(dep)
            elif dep[1] > unique[found][1]:
                unique[found] = dep

        var kept = List[DepEdge]()
        for edge in self.edges:
            if edge.owner_id != id:
                kept.append(edge)
        for dep in unique:
            kept.append(DepEdge(id, dep[0], dep[1]))
        self.edges = kept^

        var i = self._index(id)
        if i < 0:
            var node = DepState(id)
            node.computed = True
            self.entries.append(node)
        else:
            var node = self.entries[i]
            node.computed = True
            self.entries[i] = node

    def _drop_dependencies(mut self, id: UInt64):
        var kept = List[DepEdge]()
        for edge in self.edges:
            if edge.owner_id != id:
                kept.append(edge)
        self.edges = kept^

    def mark_verified_at(mut self, id: UInt64, epoch: Tuple[UInt64, UInt64]):
        """Stamps a node after its owner has completed pull validation for `epoch`."""
        var i = self._index(id)
        if i < 0:
            return
        var node = self.entries[i]
        if node.alive and node.has_revision and not node.needs_pull:
            node.verified_local = epoch[0]
            node.verified_global = epoch[1]
            self.entries[i] = node

    def mark_needs_pull(mut self, id: UInt64):
        """Marks a dirty computed selector whose revision requires pull validation."""
        var i = self._index(id)
        if i < 0:
            var node = DepState(id)
            node.needs_pull = True
            self.entries.append(node)
            return
        var node = self.entries[i]
        node.alive = True
        node.needs_pull = True
        node.verified_local = 0
        node.verified_global = 0
        self.entries[i] = node

    def clear(mut self, id: UInt64):
        """Marks an initialized node empty/cleared without retaining an output revision."""
        self._drop_dependencies(id)
        var i = self._index(id)
        if i < 0:
            var node = DepState(id)
            self.entries.append(node)
            return
        var node = self.entries[i]
        node.alive = True
        node.has_revision = False
        node.needs_pull = False
        node.verified_local = 0
        node.verified_global = 0
        self.entries[i] = node

    def release(mut self, id: UInt64):
        """Drops the selector; RecordedDep becomes a missed weak edge."""
        self._drop_dependencies(id)
        var i = self._index(id)
        if i >= 0:
            var node = self.entries[i]
            node.alive = False
            node.has_revision = False
            node.needs_pull = False
            node.verified_local = 0
            node.verified_global = 0
            self.entries[i] = node

    def validated_rev(self, id: UInt64) -> Optional[UInt64]:
        var i = self._index(id)
        if i < 0:
            return None
        ref node = self.entries[i]
        if not node.alive or not node.has_revision or node.needs_pull:
            return None
        return Optional[UInt64](node.revision)

    def is_verified_at(self, id: UInt64, epoch: Tuple[UInt64, UInt64]) -> Bool:
        var i = self._index(id)
        if i < 0:
            return False
        ref node = self.entries[i]
        return (
            node.alive
            and node.has_revision
            and not node.needs_pull
            and node.verified_local == epoch[0]
            and node.verified_global == epoch[1]
        )

    def try_validated_rev_inline(mut self, id: UInt64, now: Tuple[UInt64, UInt64], depth: Int) -> InlineRev:
        var i = self._index(id)
        if i < 0:
            return InlineRev.Empty()
        var node = self.entries[i]
        if not node.alive or not node.has_revision:
            return InlineRev.Empty()
        if node.verified_local == now[0] and node.verified_global == now[1]:
            return InlineRev.Rev(node.revision)
        if node.needs_pull:
            return InlineRev.NeedsPull()
        if depth == 0:
            return InlineRev.NeedsPull()
        for edge in self.edges:
            if edge.owner_id == id:
                match self.try_validated_rev_inline(edge.dependency_id, now, depth - 1):
                    case InlineRev.Rev(revision):
                        if revision != edge.revision:
                            return InlineRev.NeedsPull() if node.computed else InlineRev.Empty()
                    case InlineRev.Empty():
                        return InlineRev.NeedsPull() if node.computed else InlineRev.Empty()
                    case InlineRev.NeedsPull():
                        return InlineRev.NeedsPull()
        if node.verified_local != now[0] or node.verified_global != now[1]:
            node.verified_local = now[0]
            node.verified_global = now[1]
            self.entries[i] = node
        return InlineRev.Rev(node.revision)


struct RecordedDep(Copyable, ImplicitlyCopyable):
    """Weak-by-id dependency snapshot: selector id and output revision at first read."""

    var id_value: UInt64
    var rev_value: UInt64

    def __init__(out self, id: UInt64, rev: UInt64):
        self.id_value = id
        self.rev_value = rev

    def id(self) -> UInt64:
        return self.id_value

    def rev(self) -> UInt64:
        return self.rev_value

    def holds(self, store: DepStore) -> Bool:
        var current = store.validated_rev(self.id_value)
        return current and current.value() == self.rev_value

    def is_verified_at(self, store: DepStore, epoch: Tuple[UInt64, UInt64]) -> Bool:
        return store.is_verified_at(self.id_value, epoch)

    def try_holds_inline(self, mut store: DepStore, now: Tuple[UInt64, UInt64], depth: Int) -> InlineHold:
        match store.try_validated_rev_inline(self.id_value, now, depth):
            case InlineRev.Rev(revision):
                return InlineHold.Holds if revision == self.rev_value else InlineHold.Missed
            case InlineRev.Empty():
                return InlineHold.Missed
            case InlineRev.NeedsPull():
                return InlineHold.NeedsPull


def dedup_deps(mut deps: List[RecordedDep]):
    """Stable first-read ordering, keeping the latest revision for each selector id."""
    if len(deps) < 2:
        return
    var out = List[RecordedDep]()
    for read in range(len(deps)):
        var dep = deps[read]
        var found = -1
        for i in range(len(out)):
            if out[i].id_value == dep.id_value:
                found = i
                break
        if found < 0:
            out.append(dep)
        elif dep.rev_value > out[found].rev_value:
            out[found] = dep
    deps = out^


def all_deps_hold(deps: List[RecordedDep], store: DepStore) -> Bool:
    """Checks dependencies in first-read order and stops at the first changed/dropped node."""
    for dep in deps:
        if not dep.holds(store):
            return False
    return True


def check_deps_inline(
    deps: List[RecordedDep], mut store: DepStore, now: Tuple[UInt64, UInt64]
) -> DepsCheck:
    """Pure-state inline revision check with first-read short-circuiting."""
    for i in range(len(deps)):
        var dep = deps[i]
        match dep.try_holds_inline(store, now, MAX_INLINE_DEPTH):
            case InlineHold.Holds:
                pass
            case InlineHold.Missed:
                return DepsCheck.Missed(dep.id_value, dep.rev_value)
            case InlineHold.NeedsPull:
                return DepsCheck.NeedsPull()
    return DepsCheck.Hold()
