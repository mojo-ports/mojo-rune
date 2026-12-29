# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/prefs/store.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Owned string-store values and the per-app key used by the Prefs store backend.

Mojo 1.3 cannot hold an upstream Box<dyn StringStore>, so this port uses a concrete, copyable
StringStore value. Passing it into Prefs transfers an owned snapshot; callers can take a snapshot
back from Prefs, modify it, and install that value in another Prefs handle.

The two error classifiers `classify_js_storage_error` and `classify_storage_message` (string-only, over
`prefs/web_storage.mojo`) map storage failures to `PrefsError`. `LocalStorage` (wasm32 only) has no native
equivalent and is not ported.
"""

from std.collections import Optional
from rune_core.dirs import sanitize
from rune_core.prefs.value import PrefsEntries, parse_map_str
from rune_core.prefs.mod import PrefsError, ERR_QUOTA, ERR_BLOCKED, ERR_IO
from rune_core.prefs.web_storage import StorageErrorKind, classify_js_storage_kind, classify_storage_message_kind


def key(app_id: String) -> String:
    """The key an app's settings sit under: rune.prefs.<sanitized app id>."""
    return "rune.prefs." + sanitize(app_id)


struct StringStore(Copyable, Defaultable):
    """A small deterministic in-memory implementation of the upstream StringStore interface."""

    var keys: List[String]
    var values: List[String]

    def __init__(out self):
        self.keys = List[String]()
        self.values = List[String]()

    def len(self) -> Int:
        return len(self.keys)

    def is_empty(self) -> Bool:
        return len(self.keys) == 0

    def _index_of(self, name: String) -> Int:
        var lo = 0
        var hi = len(self.keys)
        while lo < hi:
            var mid = (lo + hi) // 2
            if self.keys[mid] == name:
                return mid
            if self.keys[mid] < name:
                lo = mid + 1
            else:
                hi = mid
        return -lo - 1

    def contains(self, name: String) -> Bool:
        return self._index_of(name) >= 0

    def get(self, name: String) -> Optional[String]:
        var i = self._index_of(name)
        if i < 0:
            return None
        return Optional[String](self.values[i])

    def set(mut self, name: String, value: String):
        var i = self._index_of(name)
        if i >= 0:
            self.values[i] = value
            return
        var at = -i - 1
        self.keys.insert(at, name)
        self.values.insert(at, value)

    def remove(mut self, name: String) -> Optional[String]:
        var i = self._index_of(name)
        if i < 0:
            return None
        var old = self.values[i]
        _ = self.keys.pop(i)
        _ = self.values.pop(i)
        return Optional[String](old)

    def clear(mut self):
        self.keys = List[String]()
        self.values = List[String]()


struct Keyed(Copyable, Movable):
    """One StringStore entry bound to the same sanitized per-app key as native Prefs."""

    var store: StringStore
    var name: String

    def __init__(out self, var store: StringStore, app_id: String):
        self.store = store^
        self.name = key(app_id)

    def entry_key(self) -> String:
        return self.name

    def get(self) -> Optional[String]:
        return self.store.get(self.name)

    def try_load(mut self) -> PrefsEntries:
        """Loads this entry or quarantines malformed JSON to the sibling .bad key."""
        var raw = self.get()
        if not raw:
            return PrefsEntries()
        var parsed = parse_map_str(raw.value())
        if parsed:
            return parsed.value().copy()
        self.store.set(self.name + ".bad", raw.value())
        _ = self.store.remove(self.name)
        return PrefsEntries()

    def set(mut self, value: String):
        self.store.set(self.name, value)

    def remove(mut self) -> Optional[String]:
        return self.store.remove(self.name)

    def clear(mut self):
        var raw = self.get()
        if raw and not parse_map_str(raw.value()):
            self.store.set(self.name + ".bad", raw.value())
        self.store.set(self.name, "{}")

    def snapshot(self) -> StringStore:
        return self.store.copy()

    def replace_store(mut self, var store: StringStore):
        self.store = store^


def _kind_to_prefs_error(kind: StorageErrorKind, detail: String) -> PrefsError:
    if kind == StorageErrorKind.QuotaExceeded:
        return PrefsError(ERR_QUOTA, detail)
    if kind == StorageErrorKind.Blocked:
        return PrefsError(ERR_BLOCKED, detail)
    # Upstream wraps the detail in io::Error::other; the port keeps the text as the message.
    return PrefsError(ERR_IO, detail)


def classify_js_storage_error(name: Optional[String], code: Optional[UInt32], detail: String) -> PrefsError:
    """Classifies a web `Storage` exception (JS `DOMException` name, legacy code, detail text)
    into a `PrefsError` of kind ERR_QUOTA, ERR_BLOCKED or ERR_IO."""
    return _kind_to_prefs_error(classify_js_storage_kind(name, code, detail), detail)


def classify_storage_message(detail: String) -> PrefsError:
    """Classifies a string-only storage failure into a `PrefsError`."""
    return _kind_to_prefs_error(classify_storage_message_kind(detail), detail)
