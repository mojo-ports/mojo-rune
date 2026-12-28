# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-json/src/object.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Insertion-ordered JSON object helpers (`Object`, and the read-only `ObjectIndex`).

Deviations: upstream switches to a SipHash open-addressed index above 32 members; here
every lookup is the linear reverse scan (the same result: last matching key wins). Hence
`ObjectIndex` is a view with no index state, and `Object` is a `List` pair without `Box`.
`FromIterator`/`Extend` become `extend`; `IntoIterator` becomes `entries()`.
"""

from rune_json.value import Value


struct Object(Copyable, Defaultable):
    var keys: List[String]
    var items: List[Value]

    def __init__(out self):
        self.keys = List[String]()
        self.items = List[Value]()

    @staticmethod
    def from_entries(var keys: List[String], var items: List[Value]) -> Object:
        var out = Object()
        out.keys = keys^
        out.items = items^
        return out^

    def len(self) -> Int:
        return len(self.keys)

    def is_empty(self) -> Bool:
        return len(self.keys) == 0

    def find_index(self, key: String) -> Optional[Int]:
        var k = len(self.keys) - 1
        while k >= 0:
            if self.keys[k] == key:
                return Optional[Int](k)
            k -= 1
        return None

    def contains_key(self, key: String) -> Bool:
        var o = self.find_index(key)
        return o.__bool__()

    def get(self, key: String) -> Optional[Value]:
        var o = self.find_index(key)
        if o:
            return Optional[Value](self.items[o.value()].copy())
        return None

    def insert(mut self, key: String, var value: Value) -> Optional[Value]:
        """Replaces the last member named `key` (returning the old value) or appends."""
        var o = self.find_index(key)
        if o:
            var pos = o.value()
            var old = self.items[pos].copy()
            self.items[pos] = value^
            return Optional[Value](old^)
        self.keys.append(key)
        self.items.append(value^)
        return None

    def remove(mut self, key: String) -> Optional[Value]:
        """Removes every member named `key`; returns the last removed value."""
        if not self.contains_key(key):
            return None
        var out_keys = List[String]()
        var out_items = List[Value]()
        var removed = Optional[Value](None)
        for k in range(len(self.keys)):
            if self.keys[k] == key:
                removed = Optional[Value](self.items[k].copy())
            else:
                out_keys.append(self.keys[k])
                out_items.append(self.items[k].copy())
        self.keys = out_keys^
        self.items = out_items^
        return removed^

    def dedup(mut self):
        """Keeps the first position of each key with its last value."""
        if len(self.keys) <= 1:
            return
        var out = Object()
        for k in range(len(self.keys)):
            _ = out.insert(self.keys[k], self.items[k].copy())
        self.keys = out.keys.copy()
        self.items = out.items.copy()

    def extend(mut self, keys: List[String], var values: List[Value]):
        for k in range(len(keys)):
            _ = self.insert(keys[k], values[k].copy())

    def into_value(self) -> Value:
        return Value.object(self.keys.copy(), self.items.copy())


struct ObjectIndex(Copyable):
    """Read-only lookup view over object members (linear scan, last match wins)."""

    var keys: List[String]
    var items: List[Value]

    def __init__(out self, keys: List[String], items: List[Value]):
        self.keys = keys.copy()
        self.items = items.copy()

    def len(self) -> Int:
        return len(self.keys)

    def is_empty(self) -> Bool:
        return len(self.keys) == 0

    def get_index(self, key: String) -> Optional[Int]:
        var k = len(self.keys) - 1
        while k >= 0:
            if self.keys[k] == key:
                return Optional[Int](k)
            k -= 1
        return None

    def get(self, key: String) -> Optional[Value]:
        var o = self.get_index(key)
        if o:
            return Optional[Value](self.items[o.value()].copy())
        return None

    def contains_key(self, key: String) -> Bool:
        var o = self.get_index(key)
        return o.__bool__()


def value_object_index(v: Value) -> Optional[ObjectIndex]:
    if v.is_object():
        return Optional[ObjectIndex](ObjectIndex(v.keys, v.items))
    return None
