# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/aliases.rs, crates/rune-text-fonts/src/fonts/collection/scan.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Localized and alternate family-name aliases for `FontCollection`, plus the `scan.rs` probes
(`probe_faces_meta`, `probe_single_face_meta`, `peek_family_names`).

Single-threaded port: upstream's private/shared (`Arc<RwLock>`) alias tables become one private map;
gauges and heap-byte accounting are left out. `localized_strings` yields the decodable records of a
name id (an undecodable record gives an empty string, as upstream's lossy `chars()` does)."""
from rune_font.be import Tag
from rune_font.name import Name
from rune_font.sfnt import FontRef, face_count
from rune_text_types.tt_css import FontFamilyName
from rune_text_types.tt_locale import FontStyle, FontWeight, FontWidth
from rune_text_fonts.collection import (
    FaceInfo,
    FamilyId,
    FontCollection,
    RegisteredGroup,
    pick_english_or_first,
    read_attributes,
    resolve_family_name_from_table,
    to_lowercase_owned,
)

comptime NAME_FAMILY = UInt16(1)
comptime NAME_TYPO_FAMILY = UInt16(16)
comptime NAME_WWS_FAMILY = UInt16(21)


def with_lowercase(s: String) -> String:
    """`with_lowercase`: the Unicode-lowercased form of `s` (ASCII fast path)."""
    return to_lowercase_owned(s)


def localized_strings(names: Name, id: UInt16) -> List[String]:
    var out = List[String]()
    for rec in names.records():
        if rec.name_id != id:
            continue
        var s = names.decode_record(rec)
        if s:
            out.append(s.take())
        else:
            out.append(String(""))
    return out^


def _is_blank(s: String) -> Bool:
    for b in s.as_bytes():
        if not (b == 32 or (b >= 9 and b <= 13)):
            return False
    return True


def for_each_face_family_name(names: Name, canonical_lower: String) -> List[String]:
    """The non-blank family-name strings `FamilyAliases` indexes for a face, in visit order:
    typographic family (ID 16), WWS family (ID 21), and legacy family (ID 1) when ID 16 is absent
    or any ID 1 string matches `canonical_lower`."""
    var out = List[String]()
    var has_typographic = False
    for s in localized_strings(names, NAME_TYPO_FAMILY):
        if not _is_blank(s):
            has_typographic = True
            out.append(s)
    for s in localized_strings(names, NAME_WWS_FAMILY):
        if not _is_blank(s):
            out.append(s)
    var id1 = localized_strings(names, NAME_FAMILY)
    var include_id1 = not has_typographic
    if not include_id1:
        for s in id1:
            if not _is_blank(s) and with_lowercase(s) == canonical_lower:
                include_id1 = True
                break
    if include_id1:
        for s in id1:
            if not _is_blank(s):
                out.append(s)
    return out^


struct FamilyAliases(Copyable):
    """Maps lowercase localized or alternate family names to the canonical family name registered
    in `FontCollection`."""

    var map: Dict[String, String]

    def __init__(out self):
        self.map = Dict[String, String]()

    def len(self) -> Int:
        return len(self.map)

    def is_empty(self) -> Bool:
        return len(self.map) == 0

    def record_faces(mut self, collection: FontCollection, data: List[UInt8], registered: List[RegisteredGroup]):
        for group in registered:
            var canonical = collection.family_name(group.family)
            if not canonical:
                continue
            var canonical_lower = with_lowercase(canonical.value())
            for font in group.faces:
                self._record_face_names(data, Int(font.index), canonical.value(), canonical_lower)

    def _record_face_names(mut self, data: List[UInt8], index: Int, canonical: String, canonical_lower: String):
        try:
            var face = FontRef(data.copy(), UInt32(index))
            var names = face.name()
            for alias in for_each_face_family_name(names, canonical_lower):
                _ = self.insert(alias, canonical, canonical_lower)
        except:
            return

    def record_requested(mut self, collection: FontCollection, requested: String, added: List[FamilyId]) -> Bool:
        if _is_blank(requested) or self.resolve_id(collection, requested):
            return False
        if len(added) != 1:
            return False
        var canonical = collection.family_name(added[0])
        if not canonical:
            return False
        return self.insert(requested, canonical.value(), with_lowercase(canonical.value()))

    def insert(mut self, alias: String, canonical: String, canonical_lower: String) -> Bool:
        var key = with_lowercase(alias)
        if len(key.as_bytes()) == 0 or key == canonical_lower:
            return False
        if key in self.map:
            return False
        self.map[key] = canonical
        return True

    def resolve_id(self, collection: FontCollection, name: String) -> Optional[FamilyId]:
        var direct = collection.family_id(name)
        if direct:
            return direct
        if self.is_empty():
            return None
        var lower = with_lowercase(name)
        var found = self.map.get(lower)
        if not found:
            return None
        return collection.family_id(found.value())

    def resolve_name(self, collection: FontCollection, name: String) -> String:
        if self.is_empty() or collection.family_id(name):
            return name
        var found = self.map.get(with_lowercase(name))
        if found:
            return found.value()
        return name

    def resolve_family_names(self, collection: FontCollection, var families: List[FontFamilyName]) -> List[FontFamilyName]:
        if self.is_empty():
            return families^
        for i in range(len(families)):
            var replace = Optional[String]()
            match families[i]:
                case FontFamilyName.Named(name):
                    if not collection.family_id(name):
                        var found = self.map.get(with_lowercase(name))
                        if found:
                            replace = found
                case _:
                    pass
            if replace:
                families[i] = FontFamilyName.Named(replace.take())
        return families^


# ------------------------------------------------------------------ scan.rs probes


def _usable_face(font: FontRef) -> Bool:
    """`CharmapIndex::new(&face).is_some()` (has a readable primary cmap subtable)."""
    try:
        var cm = font.cmap()
        var rec = font.table_record(Tag(0x636D6170))
        if not rec or cm.primary_offset == 0xFFFFFFFF:
            return False
        return Int(rec.value().offset) + Int(cm.primary_offset) <= 0xFFFFFFFF
    except:
        return False


@fieldwise_init
struct ProbedTarget(Copyable):
    var family: String
    var width: FontWidth
    var style: FontStyle
    var weight: FontWeight


def probe_faces_meta(data: List[UInt8]) -> Optional[List[ProbedTarget]]:
    var count: UInt32
    try:
        count = face_count(data)
    except:
        return None
    var out = List[ProbedTarget]()
    for i in range(Int(count)):
        try:
            var font = FontRef(data.copy(), UInt32(i))
            var names = font.name()
            var fam = resolve_family_name_from_table(names)
            if not fam:
                continue
            if not _usable_face(font):
                continue
            var a = read_attributes(font)
            out.append(ProbedTarget(fam.take(), a.width, a.style, a.weight))
        except:
            continue
    if len(out) == 0:
        return None
    return Optional[List[ProbedTarget]](out^)


@fieldwise_init
struct SingleProbe(Copyable):
    """`Some(Some((family, weight)))` is `found`; `Some(None)` is `multi`."""

    var multi: Bool
    var family: String
    var weight: FontWeight


def probe_single_face_meta(data: List[UInt8]) -> Optional[SingleProbe]:
    """`None`: zero valid faces. `multi`: more than one valid face. Otherwise the single face."""
    var count: UInt32
    try:
        count = face_count(data)
    except:
        return None
    var first = Optional[SingleProbe]()
    for i in range(Int(count)):
        try:
            var font = FontRef(data.copy(), UInt32(i))
            var names = font.name()
            var fam = resolve_family_name_from_table(names)
            if not fam:
                continue
            if not _usable_face(font):
                continue
            if first:
                return Optional[SingleProbe](SingleProbe(True, String(""), FontWeight.NORMAL()))
            var a = read_attributes(font)
            first = Optional[SingleProbe](SingleProbe(False, fam.take(), a.weight))
        except:
            continue
    return first^


def peek_family_names(data: List[UInt8]) -> List[String]:
    """Lowercased, deduplicated family names (canonical plus alias-visible alternates from `name`
    IDs 16, 21 and 1) for every face in `data`; reads only the header, directory and `name`."""
    var out = List[String]()
    var count: UInt32
    try:
        count = face_count(data)
    except:
        return out^
    for i in range(Int(count)):
        try:
            var font = FontRef(data.copy(), UInt32(i))
            var names = font.name()
            var canonical = resolve_family_name_from_table(names)
            if not canonical:
                continue
            var canonical_lower = to_lowercase_owned(canonical.value())
            for alias in for_each_face_family_name(names, canonical_lower):
                var lower = with_lowercase(alias)
                var has = False
                for e in out:
                    if e == lower:
                        has = True
                        break
                if not has:
                    out.append(lower)
            var has_c = False
            for e in out:
                if e == canonical_lower:
                    has_c = True
                    break
            if not has_c:
                out.append(canonical_lower)
        except:
            continue
    return out^
