# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/shared_fonts.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared `FontCollection`, `FamilyAliases` and `LoadedFiles` for default and repeated custom font
sets.

Deviations: no `Arc`/`OnceLock`/`Mutex` (single thread; `clone_parts` copies the values, which is
what the copy-on-write `make_shared` collection amounts to). A custom font set is identified by
its byte contents (length plus FNV-1a hash and a byte comparison) instead of `(ptr, len)`, since
Mojo has no `'static` slice identity; two equal font sets share a store, which is a superset of the
pointer-identical case. `SharedDefaultFonts.global()` and `CustomFontCache` are values owned by the
caller. `procwatch` gauges are not ported."""
from rune_text_fonts.collection import FamilyId, FontCollection
from rune_text_fonts.fonts_aliases import FamilyAliases
from rune_text_fonts.fonts_default import BundledInterMask
from rune_text_fonts.fonts_globals import FontGlobals
from rune_text_fonts.fonts_loaded_files import LoadedFiles
from rune_text_fonts.fonts_state import SharedCollectionState
from rune_text_fonts.fonts_weights import FaceWeights, same_declared

comptime MAX_CUSTOM_FONT_SETS = 8


struct SharedFontParts(Copyable):
    """Cloned per-`TextSystem` handles backed by one `SharedDefaultFonts` store."""

    var collection: FontCollection
    var registered: List[FamilyId]
    var family_aliases: FamilyAliases
    var font_files: LoadedFiles
    var state: SharedCollectionState
    var has_embedded_inter: Bool

    def __init__(
        out self,
        var collection: FontCollection,
        var registered: List[FamilyId],
        var family_aliases: FamilyAliases,
        var font_files: LoadedFiles,
        var state: SharedCollectionState,
        has_embedded_inter: Bool,
    ):
        self.collection = collection^
        self.registered = registered^
        self.family_aliases = family_aliases^
        self.font_files = font_files^
        self.state = state^
        self.has_embedded_inter = has_embedded_inter


struct SharedDefaultFonts(Copyable):
    """Template holding the default bundled faces or a cached custom font set."""

    var collection: FontCollection
    var registered: List[FamilyId]
    var family_aliases: FamilyAliases
    var font_files: LoadedFiles
    var state: SharedCollectionState
    var has_embedded_inter: Bool

    def __init__(out self, mut g: FontGlobals) raises:
        """`SharedDefaultFonts::new`: the default bundled faces."""
        self = Self.with_fonts(List[List[UInt8]](), g)

    def __init__(
        out self,
        var collection: FontCollection,
        var registered: List[FamilyId],
        var family_aliases: FamilyAliases,
        var state: SharedCollectionState,
        has_embedded_inter: Bool,
    ):
        self.collection = collection^
        self.registered = registered^
        self.family_aliases = family_aliases^
        self.font_files = LoadedFiles()
        self.state = state^
        self.has_embedded_inter = has_embedded_inter

    @staticmethod
    def with_fonts(fonts: List[List[UInt8]], mut g: FontGlobals) raises -> SharedDefaultFonts:
        return SharedDefaultFonts.with_fonts_and_weights(fonts, g.declared.copy(), g)

    @staticmethod
    def with_fonts_and_weights(
        fonts: List[List[UInt8]], faces: List[FaceWeights], mut g: FontGlobals
    ) raises -> SharedDefaultFonts:
        """A fresh store containing `fonts` (or only the Regular 400 Inter when `fonts` is empty;
        the other bundled weights are inflated lazily by `ensure_bundled_inter`)."""
        var collection = FontCollection()
        var aliases = FamilyAliases()
        var registered: List[FamilyId]
        var has_embedded_inter = False
        var mask = BundledInterMask.ALL
        if len(fonts) == 0:
            mask = BundledInterMask.REGULAR_400
            registered = g.inter.register_bundled_inter_mask(collection, mask, faces, g.ids)
        else:
            var r = g.inter.register_boot_fonts_with(collection, aliases, fonts, faces, g.ids)
            registered = r[0].copy()
            has_embedded_inter = r[1]
        return SharedDefaultFonts(collection^, registered^, aliases^, SharedCollectionState(mask), has_embedded_inter)

    def bundled_inter_mask(self) -> BundledInterMask:
        return self.state.bundled_inter_mask

    def ensure_bundled_inter(mut self, needed: BundledInterMask, mut g: FontGlobals) raises -> Bool:
        return self.state.ensure_bundled_inter_with_faces(self.collection, needed, g.declared.copy(), g)

    def warm_remaining_bundled_inter(mut self, mut g: FontGlobals) raises:
        _ = self.ensure_bundled_inter(BundledInterMask.ALL, g)

    def clone_parts(self) -> SharedFontParts:
        return SharedFontParts(
            self.collection.copy(),
            self.registered.copy(),
            self.family_aliases.copy(),
            self.font_files.copy(),
            self.state.copy(),
            self.has_embedded_inter,
        )


def _fnv(data: List[UInt8]) -> UInt64:
    var h = UInt64(0xCBF29CE484222325)
    for b in data:
        h ^= UInt64(b)
        h = h * UInt64(0x100000001B3)
    return h


struct FontSetKey(Copyable):
    """The font set (and the face-weight declaration snapshot active when it was registered) a
    store was built for."""

    var hashes: List[UInt64]
    var lens: List[Int]
    var contents: List[List[UInt8]]
    var face_weights: List[FaceWeights]

    def __init__(out self, fonts: List[List[UInt8]], faces: List[FaceWeights]):
        self.hashes = List[UInt64]()
        self.lens = List[Int]()
        self.contents = List[List[UInt8]]()
        for f in fonts:
            self.hashes.append(_fnv(f))
            self.lens.append(len(f))
            self.contents.append(f.copy())
        self.face_weights = faces.copy()

    def matches(self, fonts: List[List[UInt8]], faces: List[FaceWeights]) -> Bool:
        if len(fonts) != len(self.contents):
            return False
        for i in range(len(fonts)):
            if len(fonts[i]) != self.lens[i] or _fnv(fonts[i]) != self.hashes[i] or fonts[i] != self.contents[i]:
                return False
        return same_declared(self.face_weights, faces)


struct CustomFontCache(Copyable):
    """Bounded cache of shared font stores keyed by font set and face-weight snapshot."""

    var keys: List[FontSetKey]
    var stores: List[SharedDefaultFonts]

    def __init__(out self):
        self.keys = List[FontSetKey]()
        self.stores = List[SharedDefaultFonts]()

    def len(self) -> Int:
        return len(self.keys)

    def get_or_init(mut self, fonts: List[List[UInt8]], mut g: FontGlobals) raises -> Optional[Int]:
        """The slot of the shared store for `fonts` under the current declared face weights, or
        `None` once `MAX_CUSTOM_FONT_SETS` distinct sets are cached."""
        var faces = g.declared.copy()
        for i in range(len(self.keys)):
            if self.keys[i].matches(fonts, faces):
                return Optional[Int](i)
        if len(self.keys) >= MAX_CUSTOM_FONT_SETS:
            return None
        var store = SharedDefaultFonts.with_fonts_and_weights(fonts, faces, g)
        self.keys.append(FontSetKey(fonts, faces))
        self.stores.append(store^)
        return Optional[Int](len(self.keys) - 1)
