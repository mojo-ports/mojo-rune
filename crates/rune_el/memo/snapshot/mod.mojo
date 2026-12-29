# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/memo/snapshot.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Component history is read from the start of a commit, even when measurement retries.

Deviations from the Rust module (recorded per the plan's notes):
- `SCOPES` (a thread-local stack of `TypeId -> key -> Rc<dyn Any>` maps) is an explicit
  `SnapshotStore` the caller owns. Thread rule: no thread-local storage in the port.
- Values are a closed set of kinds (`SnapshotValue`: Bool or Int) instead of `Rc<dyn Any>`.
  A history is keyed by (kind, key), which is the `TypeId` plus key of the Rust map.
- `enter` / `leave` replace the drop-based `Guard`. Unwinding is not ported, so `leave` must be
  called explicitly.
- Values are copied by value, not `Rc`-shared. Outside a commit `snapshot_*` returns `value`.
"""


comptime KIND_BOOL: UInt8 = 0
comptime KIND_INT: UInt8 = 1


struct SnapshotEntry(Movable):
    """One stored history: its kind, key and value."""

    var kind: UInt8
    var key: String
    var flag: Bool
    var number: Int

    def __init__(out self, kind: UInt8, key: String, flag: Bool, number: Int):
        self.kind = kind
        self.key = key.copy()
        self.flag = flag
        self.number = number


struct SnapshotStore(Movable):
    """The commit scopes. Each scope holds the histories first seen in that commit."""

    var scopes: List[List[SnapshotEntry]]

    def __init__(out self):
        self.scopes = List[List[SnapshotEntry]]()


def enter(mut store: SnapshotStore):
    """`enter()` as an enter step: one scope surrounds every measurement pass of a commit."""
    store.scopes.append(List[SnapshotEntry]())


def leave(mut store: SnapshotStore):
    """The `Drop` of `Guard` as an explicit step: pops the innermost scope."""
    if len(store.scopes) > 0:
        _ = store.scopes.pop()


def _find(scope: List[SnapshotEntry], kind: UInt8, key: String) -> Int:
    for i in range(len(scope)):
        if scope[i].kind == kind and scope[i].key == key:
            return i
    return -1


def snapshot_bool(mut store: SnapshotStore, key: String, value: Bool) -> Bool:
    """`snapshot::<bool>(key, value)`: the first value seen in this commit for `key`."""
    if len(store.scopes) == 0:
        return value
    var index = len(store.scopes) - 1
    var at = _find(store.scopes[index], KIND_BOOL, key)
    if at >= 0:
        return store.scopes[index][at].flag
    store.scopes[index].append(SnapshotEntry(KIND_BOOL, key, value, 0))
    return value


def snapshot_int(mut store: SnapshotStore, key: String, value: Int) -> Int:
    """`snapshot::<i32>(key, value)` for the Int kind: the first value seen in this commit."""
    if len(store.scopes) == 0:
        return value
    var index = len(store.scopes) - 1
    var at = _find(store.scopes[index], KIND_INT, key)
    if at >= 0:
        return store.scopes[index][at].number
    store.scopes[index].append(SnapshotEntry(KIND_INT, key, False, value))
    return value
