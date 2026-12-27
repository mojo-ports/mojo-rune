# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/family_features.rs, crates/rune-text-types/src/font_types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Per-font-family default OpenType features, scoped strictly to runs resolved to that family.

`FamilyFeatureMap` is the lowercase-family -> deduplicated `(tag, value)` list map of
`rune_text_types::font_types`. `family_features_map_hash` is a Mojo FNV-1a mix, not upstream's
`KeyHasher` (not ported): it is a cache-key discriminant only, `0` iff the map is empty, so its
numeric value differs from Rust. The `FontState` methods are in `fonts_state.mojo`."""
from rune_text_types.engine_types import ByteTag, Feature
from rune_text_types.tt_css import parse_css_features
from rune_text_types.tt_span import push_feature
from rune_text_fonts.collection import to_lowercase_owned
from rune_text_fonts.fonts_util import trim

comptime MAX_BLOB_CACHE = 512


def ligatures_off() -> List[Feature]:
    return [
        Feature(ByteTag(108, 105, 103, 97), 0),  # liga
        Feature(ByteTag(99, 108, 105, 103), 0),  # clig
        Feature(ByteTag(99, 97, 108, 116), 0),  # calt
        Feature(ByteTag(100, 108, 105, 103), 0),  # dlig
    ]


def normalize_family_feature_key(family: String) -> Optional[String]:
    """Trims, strips matching single or double quotes, folds to lowercase; `None` when empty."""
    var s = trim(family)
    var b = s.as_bytes()
    if len(b) >= 2 and ((b[0] == 34 and b[len(b) - 1] == 34) or (b[0] == 39 and b[len(b) - 1] == 39)):
        s = trim(String(String(s)[byte = 1 : len(b) - 1]))
    if len(s.as_bytes()) == 0:
        return None
    return Optional[String](to_lowercase_owned(s))


def normalize_feature_list(features: List[Feature]) -> List[Feature]:
    var out = List[Feature]()
    for f in features:
        push_feature(out, f.tag, f.value)
    return out^


def features_eq(a: List[Feature], b: List[Feature]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i].tag != b[i].tag or a[i].value != b[i].value:
            return False
    return True


struct FamilyFeatureMap(Copyable):
    """Sorted by key like `BTreeMap`."""

    var keys: List[String]
    var vals: List[List[Feature]]

    def __init__(out self):
        self.keys = List[String]()
        self.vals = List[List[Feature]]()

    def __len__(self) -> Int:
        return len(self.keys)

    def is_empty(self) -> Bool:
        return len(self.keys) == 0

    def find(self, key: String) -> Int:
        for i in range(len(self.keys)):
            if self.keys[i] == key:
                return i
        return -1

    def get(self, key: String) -> Optional[List[Feature]]:
        var i = self.find(key)
        if i < 0:
            return None
        return Optional[List[Feature]](self.vals[i].copy())

    def remove(mut self, key: String) -> Bool:
        var i = self.find(key)
        if i < 0:
            return False
        _ = self.keys.pop(i)
        _ = self.vals.pop(i)
        return True

    def insert(mut self, key: String, var feats: List[Feature]):
        var i = self.find(key)
        if i >= 0:
            self.vals[i] = feats^
            return
        var at = len(self.keys)
        for j in range(len(self.keys)):
            if key < self.keys[j]:
                at = j
                break
        self.keys.insert(at, key)
        self.vals.insert(at, feats^)

    def clear(mut self):
        self.keys.clear()
        self.vals.clear()

    def __eq__(self, o: FamilyFeatureMap) -> Bool:
        if len(self.keys) != len(o.keys):
            return False
        for i in range(len(self.keys)):
            var j = o.find(self.keys[i])
            if j < 0 or not features_eq(self.vals[i], o.vals[j]):
                return False
        return True


def build_family_feature_map(entries: List[Tuple[String, String]]) -> FamilyFeatureMap:
    """Entries with an empty name or empty parsed list remove any earlier entry for that family."""
    var m = FamilyFeatureMap()
    for e in entries:
        var key = normalize_family_feature_key(e[0])
        if not key:
            continue
        var feats = parse_css_features(e[1])
        if len(feats) == 0:
            _ = m.remove(key.value())
        else:
            m.insert(key.value(), feats^)
    return m^


def family_features_map_hash(m: FamilyFeatureMap) -> UInt64:
    if m.is_empty():
        return 0
    var h = UInt64(0x6661_6D66_6561_7401)
    var prime = UInt64(0x0000_0100_0000_01B3)
    for i in range(len(m.keys)):
        for b in m.keys[i].as_bytes():
            h = (h ^ UInt64(b)) * prime
        h = (h ^ 0xFF) * prime
        for f in m.vals[i]:
            for k in range(4):
                h = (h ^ UInt64(f.tag[k])) * prime
            h = (h ^ UInt64(f.value & 0xFF)) * prime
            h = (h ^ UInt64(f.value >> 8)) * prime
    return h if h != 0 else UInt64(1)


def resolve_tracked(family_defaults: Optional[List[Feature]], explicit_trak: Optional[Bool]) -> Bool:
    """Whether AAT `trak` tracking is on: explicit setting, else the family's last `trak` default,
    else true."""
    if explicit_trak:
        return explicit_trak.value()
    if family_defaults:
        var d = family_defaults.value().copy()
        var trak = ByteTag(116, 114, 97, 107)
        for k in range(len(d)):
            var f = d[len(d) - 1 - k]
            if f.tag == trak:
                return f.value != 0
    return True


def _push_engine_feature(mut out: List[Feature], feat: Feature):
    push_feature(out, feat.tag, feat.value)


def merge_family_features(
    family_defaults: List[Feature],
    base: List[Feature],
    explicit_trak: Optional[Bool],
    mono_off: Optional[List[Feature]],
    span_extra: List[Feature],
) -> List[Feature]:
    var out = List[Feature]()
    for f in family_defaults:
        push_feature(out, f.tag, f.value)
    for f in base:
        push_feature(out, f.tag, f.value)
    if explicit_trak:
        var trak = ByteTag(116, 114, 97, 107)
        for i in range(len(out)):
            if out[i].tag == trak:
                out[i].value = UInt16(1 if explicit_trak.value() else 0)
                break
    if mono_off:
        for f in mono_off.value():
            push_feature(out, f.tag, f.value)
    for f in span_extra:
        push_feature(out, f.tag, f.value)
    return out^


def mono_span_features(
    mono_style: Bool,
    features: List[Feature],
    explicit_trak: Optional[Bool],
    unligated: List[Feature],
    predicted_family_defaults: Optional[List[Feature]],
) -> List[Feature]:
    """Pass 1 features for `Span::mono`: the predicted family defaults count only when the whole
    element is already monospace."""
    if mono_style and predicted_family_defaults and len(predicted_family_defaults.value()) != 0:
        return merge_family_features(
            predicted_family_defaults.value(), features, explicit_trak, Optional[List[Feature]](ligatures_off()), List[Feature]()
        )
    return unligated.copy()
