# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/default_fonts.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The fonts text falls back to when the app registers none: Inter (Regular, Medium, SemiBold),
pre-packed as raw DEFLATE streams and inflated lazily per face.

Native (`not wasm32`) branch only. The packed assets are read from `assets_dir` at first use and
inflated with `deflate/`; the inflated blob (and so its id) is cached in `InterCache`, the stand-in
for upstream's process-wide `NATIVE_INTER_BLOBS` `OnceLock`s. The web branch (cut Inter, IBM Plex
Mono) is `register_web_boot_fonts_with` over `assets/web/first/` (the test-hooks build)."""
from rune_text_fonts.fonts_aliases import FamilyAliases
from rune_text_fonts.fonts_blob import BlobIds, FontBlob
from rune_text_fonts.fonts_weights import FaceWeights, register_canonical_blob_with, register_with
from rune_text_fonts.collection import FamilyId, FontCollection
from rune_text_fonts.fonts_inflate import inflate_raw_stream

comptime BUNDLED_INTER_FAMILY = "Inter"
comptime UNPACKED_NATIVE_INTER_LENS = (411640, 417300, 419744)


def bundled_inter_weight(i: Int) -> Float32:
    if i == 0:
        return 400.0
    if i == 1:
        return 500.0
    return 600.0


@fieldwise_init
struct BundledInterMask(Copyable, ImplicitlyCopyable, Equatable):
    var _bits: UInt8

    comptime NONE = BundledInterMask(0)
    comptime REGULAR_400 = BundledInterMask(1)
    comptime MEDIUM_500 = BundledInterMask(2)
    comptime SEMIBOLD_600 = BundledInterMask(4)
    comptime ALL = BundledInterMask(7)

    def __eq__(self, o: BundledInterMask) -> Bool:
        return self._bits == o._bits

    def bits(self) -> UInt8:
        return self._bits

    @staticmethod
    def from_bits(bits: UInt8) -> BundledInterMask:
        return BundledInterMask(bits & 7)

    def is_empty(self) -> Bool:
        return self._bits == 0

    def contains(self, other: BundledInterMask) -> Bool:
        return (self._bits & other._bits) == other._bits

    def union(self, other: BundledInterMask) -> BundledInterMask:
        return BundledInterMask(self._bits | other._bits)

    def difference(self, other: BundledInterMask) -> BundledInterMask:
        return BundledInterMask(self._bits & ~other._bits & 7)

    @staticmethod
    def for_weight(weight: Float32, has_face_weight_overrides: Bool) -> BundledInterMask:
        if has_face_weight_overrides:
            return BundledInterMask(6)
        if not isfinite_f(weight) or weight <= 400.0:
            return BundledInterMask.NONE
        if weight <= 500.0:
            return BundledInterMask.MEDIUM_500
        if weight < 550.0:
            return BundledInterMask(6)
        return BundledInterMask.SEMIBOLD_600


def isfinite_f(x: Float32) -> Bool:
    return x == x and x - x == 0.0


def _read(path: String) raises -> List[UInt8]:
    with open(path, "r") as f:
        return f.read_bytes()


struct InterCache(Copyable):
    """Lazily inflated native Inter blobs, shared by every state built from the same globals."""

    var assets_dir: String
    var blobs: List[Optional[FontBlob]]
    var embedded: List[Optional[FontBlob]]

    def __init__(out self, assets_dir: String):
        self.assets_dir = assets_dir
        self.blobs = List[Optional[FontBlob]]()
        self.embedded = List[Optional[FontBlob]]()
        for _ in range(3):
            self.blobs.append(None)
            self.embedded.append(None)

    def embedded_inter_blob(mut self, i: Int, mut ids: BlobIds) raises -> FontBlob:
        """The cached cut-Inter face `i` (Regular, Medium, SemiBold) of `assets/web/first/`."""
        if not self.embedded[i]:
            var names = ["Inter-Regular.ttf", "Inter-Medium.ttf", "Inter-SemiBold.ttf"]
            self.embedded[i] = Optional[FontBlob](FontBlob(_read(self.assets_dir + "/web/first/" + names[i]), ids))
        return self.embedded[i].value().copy()

    def is_embedded_inter_blob_id(self, blob_id: UInt64) -> Bool:
        for b in self.embedded:
            if b and b.value().id() == blob_id:
                return True
        return False

    def register_web_boot_fonts_with(
        mut self,
        mut collection: FontCollection,
        mut family_aliases: FamilyAliases,
        fonts: List[List[UInt8]],
        faces: List[FaceWeights],
        embed_inter: Bool,
        embed_mono: Bool,
        mut ids: BlobIds,
    ) raises -> Tuple[List[FamilyId], Bool]:
        """`(registered, has_embedded_inter)`: the app's own fonts first; each embedded family
        (cut Inter, IBM Plex Mono) fills in only when the app brought none of it."""
        var registered = List[FamilyId]()
        for data in fonts:
            var added = register_with(collection, family_aliases, ids, data, faces)
            _sort_ids(added)
            for a in added:
                registered.append(a)
        var has_embedded_inter = False
        if embed_inter and (len(fonts) == 0 or not family_aliases.resolve_id(collection, String(BUNDLED_INTER_FAMILY))):
            for i in range(3):
                var added = register_canonical_blob_with(
                    collection, self.embedded_inter_blob(i, ids), String(BUNDLED_INTER_FAMILY), bundled_inter_weight(i), faces
                )
                if len(fonts) == 0:
                    _sort_ids(added)
                    for a in added:
                        registered.append(a)
            has_embedded_inter = True
        if embed_mono and (len(fonts) == 0 or not family_aliases.resolve_id(collection, String("IBM Plex Mono"))):
            var added = register_with(
                collection, family_aliases, ids, _read(self.assets_dir + "/IBMPlexMono-Regular.ttf"), faces
            )
            if len(fonts) == 0:
                _sort_ids(added)
                for a in added:
                    registered.append(a)
        return (registered^, has_embedded_inter)

    def _file(self, i: Int) -> String:
        if i == 0:
            return "Inter-Regular.ttf.deflate"
        if i == 1:
            return "Inter-Medium.ttf.deflate"
        return "Inter-SemiBold.ttf.deflate"

    def blob(mut self, i: Int, mut ids: BlobIds) raises -> FontBlob:
        if not self.blobs[i]:
            var packed = _read(self.assets_dir + "/" + self._file(i))
            var raw = List[UInt8]()
            _ = inflate_raw_stream(packed, 0, raw, 1048576)
            self.blobs[i] = Optional[FontBlob](FontBlob(raw^, ids))
        return self.blobs[i].value().copy()

    def preinflate_bundled_inter_mask(mut self, mask: BundledInterMask, mut ids: BlobIds) raises:
        for i in range(3):
            if (mask.bits() & (UInt8(1) << UInt8(i))) != 0:
                _ = self.blob(i, ids)

    def register_bundled_inter_mask(
        mut self,
        mut collection: FontCollection,
        mask: BundledInterMask,
        faces: List[FaceWeights],
        mut ids: BlobIds,
    ) raises -> List[FamilyId]:
        var registered = List[FamilyId]()
        for i in range(3):
            if (mask.bits() & (UInt8(1) << UInt8(i))) == 0:
                continue
            var added = register_canonical_blob_with(
                collection, self.blob(i, ids), String(BUNDLED_INTER_FAMILY), bundled_inter_weight(i), faces
            )
            _sort_ids(added)
            for a in added:
                registered.append(a)
        return registered^

    def register_bundled_fonts(
        mut self, mut collection: FontCollection, faces: List[FaceWeights], mut ids: BlobIds
    ) raises -> List[FamilyId]:
        return self.register_bundled_inter_mask(collection, BundledInterMask.ALL, faces, ids)

    def register_boot_fonts_with(
        mut self,
        mut collection: FontCollection,
        mut family_aliases: FamilyAliases,
        fonts: List[List[UInt8]],
        faces: List[FaceWeights],
        mut ids: BlobIds,
    ) raises -> Tuple[List[FamilyId], Bool]:
        """`(registered, has_embedded_inter)`; the second is always false natively."""
        var registered = List[FamilyId]()
        if len(fonts) == 0:
            registered = self.register_bundled_fonts(collection, faces, ids)
        else:
            for data in fonts:
                var added = register_with(collection, family_aliases, ids, data, faces)
                _sort_ids(added)
                for a in added:
                    registered.append(a)
        return (registered^, False)


def _sort_ids(mut ids: List[FamilyId]):
    """`small_sort_unstable_by(ids, a < b)` on `FamilyId`."""
    for i in range(1, len(ids)):
        var j = i
        while j > 0 and ids[j].raw < ids[j - 1].raw:
            var t = ids[j]
            ids[j] = ids[j - 1]
            ids[j - 1] = t
            j -= 1
