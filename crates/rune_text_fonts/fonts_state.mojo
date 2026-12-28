# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/state.rs, families.rs, script_fonts.rs, family_features.rs, language.rs, full_faces.rs, lazy_pua.rs, on_demand.rs, shared_fonts.rs, system_fonts.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Encapsulated font state (`FontState`): collection, family slots, aliases, per-script fallbacks,
per-family features, tracking / hidden-axis / extents caches, deferred PUA and on-demand fonts, and
the pending invalidation effects. The `impl FontState` blocks of the listed upstream files are
methods here, taking the process-wide registries as an explicit `mut g: FontGlobals`.

Deviations: no gauges, heap-byte accounting or `Rc`; the shared store (`shared_fonts.rs`) is a value
(`SharedCollectionState`: mutation epochs and the bundled Inter mask) with no sibling-window
sharing; `family_covers_cjk` is `sysfont_cjk_coverage.face_covers_cjk` (step 40, `text_sysfonts/`). `request_on_demand_fonts` takes the
uncovered ranges of a `ShapedRuns` and `try_*` hooks that need threads are not ported."""
from rune_core.tok import Family, TextStyle
from std.os import getenv
from std.sys.info import CompilationTarget
from rune_text_types.tt_css import FontFamilyName
from rune_text_types.tt_span import Span, SpanStyle
from rune_text_fonts.fonts_inter_demand import EmbeddedInterDemand, layout_demands_embedded_inter
from rune_text_types.tt_locale import Attributes, FallbackKey, FontStyle, FontWeight, FontWidth, Language, Script
from rune_text_types.engine_types import Feature, Variation
from rune_font.sfnt import FontRef
from rune_text_fonts.sysfont_cjk_coverage import face_covers_cjk
from rune_text_fonts.fallback import RouteRange
from rune_text_fonts.collection import FamilyId, FontCollection, MatchedFace
from rune_text_fonts.trak import Trak, Traks
from rune_text_fonts.fonts_blob import BlobIds, FontBlob, normalize_static_font
from rune_text_fonts.sysfont_preload import SystemFontPreloader
from rune_text_fonts.sysfont_blob_cache import PreloadedSystemFont
from rune_text_fonts.sysfont_switch_env import system_fonts_disabled_by_env
from rune_text_fonts.sysfont_linux_symbol_families import linux_symbol_family_names
from rune_text_fonts.fonts_aliases import FamilyAliases, with_lowercase
from rune_text_fonts.fonts_weights import (
    FaceWeights,
    register_blob_with,
    replace_blob_with,
)
from rune_text_fonts.fonts_default import BundledInterMask
from rune_text_fonts.fonts_features import (
    FamilyFeatureMap,
    MAX_BLOB_CACHE,
    family_features_map_hash,
    features_eq,
    normalize_family_feature_key,
    normalize_feature_list,
)
from rune_text_fonts.fonts_scripts import ScriptFallbackMap, css_or_named, normalize_emoji_family, parse_script_families
from rune_text_fonts.fonts_active_ids import ActiveFamilyIdCache, ActiveSyncKey
from rune_text_fonts.fonts_lazy_pua import FamilyRange, LazyPuaState, Range, StaticFont, contains_pua, LP_PENDING, step_pua_observed, step_materialized, LazyPuaEffect
from rune_text_fonts.fonts_on_demand import LazyFont, OnDemandState, UncoveredList, collect_matching_urls
from rune_text_fonts.fonts_loaded_files import LoadedFiles, ShapedRuns
from rune_text_fonts.fonts_system_weight import Faces
from rune_text_fonts.fonts_family_names import ParsedLists, family_list, family_list_cached, named_list, named_list_cached, named_list_uses_system_mono, names_system_mono, slot_resolves
from rune_text_fonts.fonts_hidden_axes import hidden_axes
from rune_text_fonts.fonts_globals import (
    FontGlobals,
    RegisteredFace,
    LOCAL_EPOCH_BIT,
    MODE_ADDITIVE,
    MODE_REPLACE,
    TLS_OVERRIDE_SHIFT,
    MAX_FONT_BYTES,
)
from rune_text_fonts.fonts_language import register as register_cjk, of_text
from rune_text_fonts.fonts_util import eq_ignore_ascii_case
from rune_text_fonts.woff2_decode import decode_if_woff2

comptime INV_NONE = 0
comptime INV_SYSTEM_FALLBACK = 1
comptime INV_DROP_ALL = 2


def merge_invalidation(cur: Int, next: Int) -> Int:
    if cur == INV_DROP_ALL or next == INV_DROP_ALL:
        return INV_DROP_ALL
    if cur == INV_SYSTEM_FALLBACK or next == INV_SYSTEM_FALLBACK:
        return INV_SYSTEM_FALLBACK
    return INV_NONE


@fieldwise_init
struct FontEffects(Copyable):
    var invalidation: Int
    var sync_gauge: Bool

    def is_empty(self) -> Bool:
        return self.invalidation == INV_NONE and not self.sync_gauge


@fieldwise_init
struct SharedRuntimeFaces(Copyable):
    """Count and registered `FamilyId`s of runtime-added faces already swapped into the collection."""

    var applied: Int
    var families: List[FamilyId]
    var replaced_inter: Bool

    def __init__(out self):
        self.applied = 0
        self.families = List[FamilyId]()
        self.replaced_inter = False


struct SharedCollectionState(Copyable):
    """Coordinates collection-wide mutations (epochs, the bundled Inter mask, applied runtime faces
    and the union of CJK fallbacks). The mutex/atomic wrappers of upstream are plain fields: one
    thread."""

    var faces_applied: SharedRuntimeFaces
    var cjk_fallbacks: List[FamilyId]
    var mutation_epoch: UInt64
    var non_additive_mutation_epoch: UInt64
    var bundled_inter_mask: BundledInterMask

    def __init__(out self, mask: BundledInterMask):
        self.faces_applied = SharedRuntimeFaces()
        self.cjk_fallbacks = List[FamilyId]()
        self.mutation_epoch = 0
        self.non_additive_mutation_epoch = 0
        self.bundled_inter_mask = mask

    def __init__(out self):
        self = Self(BundledInterMask.ALL)

    def bump_mutation_epoch(mut self):
        self.mutation_epoch += 1
        self.non_additive_mutation_epoch += 1

    def ensure_bundled_inter_with_faces(
        mut self,
        mut collection: FontCollection,
        needed: BundledInterMask,
        faces: List[FaceWeights],
        mut g: FontGlobals,
    ) raises -> Bool:
        """Inflates and registers every bundled Inter face of `needed` still missing. Purely
        additive: leaves `non_additive_mutation_epoch` unchanged."""
        if needed.is_empty():
            return False
        if self.bundled_inter_mask.contains(needed):
            return False
        var missing = needed.difference(self.bundled_inter_mask)
        g.inter.preinflate_bundled_inter_mask(missing, g.ids)
        _ = g.inter.register_bundled_inter_mask(collection, missing, faces, g.ids)
        self.bundled_inter_mask = self.bundled_inter_mask.union(missing)
        self.mutation_epoch += 1
        return True


struct Fallbacks(Copyable):
    var own_families: List[FamilyId]
    var cjk_families: List[FamilyId]
    var system_cjk: List[FamilyId]
    var unresolved_chars: List[UInt32]
    var unresolved_overflow: Bool
    var unresolved_resolved_epoch: UInt64
    var cjk_register_deferred: Bool
    var cjk_register_dirty: Bool

    def __init__(out self):
        self.own_families = List[FamilyId]()
        self.cjk_families = List[FamilyId]()
        self.system_cjk = List[FamilyId]()
        self.unresolved_chars = List[UInt32]()
        self.unresolved_overflow = False
        self.unresolved_resolved_epoch = 0
        self.cjk_register_deferred = False
        self.cjk_register_dirty = False

    def clear_color_family_cache(mut self):
        pass

    def clear_unresolved_chars(mut self):
        self.unresolved_chars.clear()
        self.unresolved_overflow = False

    def record_unresolved_char(mut self, ch: UInt32):
        if self.unresolved_overflow:
            return
        for c in self.unresolved_chars:
            if c == ch:
                return
        if len(self.unresolved_chars) >= 64:
            self.unresolved_chars.clear()
            self.unresolved_overflow = True
            return
        self.unresolved_chars.append(ch)

    def mark_unresolved_overflow(mut self):
        self.unresolved_chars.clear()
        self.unresolved_overflow = True

    def bump_unresolved_resolved(mut self):
        self.unresolved_resolved_epoch += 1
        self.clear_unresolved_chars()


def fam_key(family: Family, weight: Float32, italic: Bool) -> String:
    var k: String
    match family:
        case Family.Sans():
            k = "s"
        case Family.Mono():
            k = "m"
        case Family.Named(n):
            k = "n:" + n
        case Family.SystemMono():
            k = "y"
    return k + "|" + String(Int(weight.to_bits())) + "|" + ("1" if italic else "0")


def _named(list: List[FontFamilyName]) -> List[String]:
    var out = List[String]()
    for f in list:
        match f:
            case FontFamilyName.Named(n):
                out.append(n)
            case _:
                pass
    return out^


def _opt_str_eq(a: Optional[String], b: Optional[String]) -> Bool:
    if a and b:
        return a.value() == b.value()
    return (not a) and (not b)


def _lang_eq(a: Optional[Language], b: Optional[Language]) -> Bool:
    if a and b:
        return a.value() == b.value()
    return (not a) and (not b)


def _has_id(ids: List[FamilyId], id: FamilyId) -> Bool:
    for i in ids:
        if i == id:
            return True
    return False


def _ids_eq(a: List[FamilyId], b: List[FamilyId]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


struct FontState(Movable):
    var fonts: FontCollection
    var families: Tuple[String, String]
    var chosen: UInt64
    var language: Optional[Language]
    var language_epoch: UInt64
    var faces_taken: Int
    var has_embedded_inter: Bool
    var local_embedded_inter: Optional[EmbeddedInterDemand]
    var symbol_families: List[String]
    var emoji: Optional[String]
    var preferred_emoji: Optional[String]
    var script_fallbacks: ScriptFallbackMap
    var script_fonts_epoch: UInt64
    var family_features: FamilyFeatureMap
    var family_features_hash: UInt64
    var family_features_epoch: UInt64
    var primary_family_features: Dict[String, Optional[List[Feature]]]
    var parsed_lists: ParsedLists
    var cand_index: Dict[String, Int]
    var cand_lists: List[List[FontFamilyName]]
    var cand_names: List[List[String]]
    var family_feature_blobs: Dict[String, Optional[List[Feature]]]
    var math: Optional[List[String]]
    var mono_scripts: Optional[List[String]]
    var system_mono_list: Optional[List[String]]
    var system_mono_epoch: UInt64
    var slot_system_mono: Tuple[Bool, Bool]
    var scripts: UInt64
    var font_files: LoadedFiles
    var has_shared: Bool
    var shared_fonts: SharedCollectionState
    var fallbacks: Fallbacks
    var system_faces: Faces
    var family_aliases: FamilyAliases
    var installed: List[String]
    var pending_installed: List[String]
    var installed_lists: List[String]
    var traks: Traks
    var primary_traks: Dict[String, Optional[Trak]]
    var primary_axes_cache: Dict[String, List[Variation]]
    var primary_extents_cache: Dict[String, Optional[Tuple[Float32, Float32]]]
    var primary_extents_stamp: List[UInt64]
    var primary_extents_slots: Tuple[String, String]
    var primary_extents_sys_mono: List[String]
    var primary_extents_hits: UInt32
    var primary_extents_misses: UInt32
    var isolated: Bool
    var local_lazy_pua: Optional[LazyPuaState]
    var lazy_pua_reg_epoch: UInt64
    var local_on_demand: Optional[OnDemandState]
    var local_on_demand_has_fetcher: Bool
    var local_on_demand_fetched: List[String]
    var on_demand_reg_epoch: UInt64
    var on_demand_fallback_epoch: UInt64
    var system_fonts: Optional[Bool]
    var has_unresolved_fallback: Bool
    var measured_unresolved_fallback: Bool
    var active_ids: ActiveFamilyIdCache
    var invalidation_epoch: UInt64
    var pending_effects: FontEffects
    var system_preloader: SystemFontPreloader[CompilationTarget.is_macos()]
    var system_blob_ids: BlobIds

    def __init__(out self):
        self.fonts = FontCollection()
        self.families = (String(""), String(""))
        self.chosen = 0
        self.language = None
        self.language_epoch = 0
        self.faces_taken = 0
        self.has_embedded_inter = False
        self.local_embedded_inter = None
        self.symbol_families = List[String]()
        self.emoji = None
        self.preferred_emoji = None
        self.script_fallbacks = ScriptFallbackMap()
        self.script_fonts_epoch = 0
        self.family_features = FamilyFeatureMap()
        self.family_features_hash = 0
        self.family_features_epoch = 0
        self.primary_family_features = Dict[String, Optional[List[Feature]]]()
        self.parsed_lists = ParsedLists()
        self.cand_index = Dict[String, Int]()
        self.cand_lists = List[List[FontFamilyName]]()
        self.cand_names = List[List[String]]()
        self.family_feature_blobs = Dict[String, Optional[List[Feature]]]()
        self.math = None
        self.mono_scripts = None
        self.system_mono_list = None
        self.system_mono_epoch = 0
        self.slot_system_mono = (False, False)
        self.scripts = 0
        self.font_files = LoadedFiles()
        self.has_shared = False
        self.shared_fonts = SharedCollectionState(BundledInterMask.ALL)
        self.fallbacks = Fallbacks()
        self.system_faces = Faces()
        self.family_aliases = FamilyAliases()
        self.installed = List[String]()
        self.pending_installed = List[String]()
        self.installed_lists = List[String]()
        self.traks = Traks()
        self.primary_traks = Dict[String, Optional[Trak]]()
        self.primary_axes_cache = Dict[String, List[Variation]]()
        self.primary_extents_cache = Dict[String, Optional[Tuple[Float32, Float32]]]()
        self.primary_extents_stamp = List[UInt64]()
        for _ in range(8):
            self.primary_extents_stamp.append(0)
        self.primary_extents_slots = (String(""), String(""))
        self.primary_extents_sys_mono = List[String]()
        self.primary_extents_hits = 0
        self.primary_extents_misses = 0
        self.isolated = False
        self.local_lazy_pua = None
        self.lazy_pua_reg_epoch = 0
        self.local_on_demand = None
        self.local_on_demand_has_fetcher = False
        self.local_on_demand_fetched = List[String]()
        self.on_demand_reg_epoch = 0
        self.on_demand_fallback_epoch = 0
        self.system_fonts = None
        self.has_unresolved_fallback = False
        self.measured_unresolved_fallback = False
        self.active_ids = ActiveFamilyIdCache()
        self.invalidation_epoch = 0
        self.pending_effects = FontEffects(INV_NONE, False)
        self.system_preloader = SystemFontPreloader[CompilationTarget.is_macos()]()
        self.system_blob_ids = BlobIds()

    # ------------------------------------------------------------ state.rs

    def take_effects(mut self) -> FontEffects:
        var e = self.pending_effects.copy()
        self.pending_effects = FontEffects(INV_NONE, False)
        return e^

    def clear_pending_invalidation(mut self):
        self.pending_effects.invalidation = INV_NONE

    def clear_primary_caches(mut self):
        self.primary_traks.clear()
        self.primary_axes_cache.clear()
        self.primary_extents_cache.clear()
        self.primary_family_features.clear()
        self.family_feature_blobs.clear()

    def release_primary_caches(mut self):
        self.clear_primary_caches()
        self.primary_extents_slots = (String(""), String(""))
        self.primary_extents_sys_mono = List[String]()
        self.active_ids.clear()
        self.sync_fonts_gauge()

    def drop_shaped(mut self):
        self.has_unresolved_fallback = False
        self.fallbacks.clear_unresolved_chars()
        self.clear_primary_caches()
        self.invalidation_epoch += 1
        self.pending_effects.invalidation = merge_invalidation(self.pending_effects.invalidation, INV_DROP_ALL)

    def invalidate_for_system_fallback(mut self):
        self.note_sync_fallback_resolved()
        self._clear_for_system_fallback()

    def _clear_for_system_fallback(mut self):
        self.has_unresolved_fallback = False
        self.clear_primary_caches()
        self.invalidation_epoch += 1
        self.pending_effects.invalidation = merge_invalidation(self.pending_effects.invalidation, INV_SYSTEM_FALLBACK)

    def has_unresolved_or_pending_fallback(self) -> Bool:
        return self.has_unresolved_fallback or len(self.pending_installed) != 0

    def clear_pending_installed(mut self, name: String):
        if len(self.pending_installed) != 0:
            var lower = with_lowercase(name)
            var kept = List[String]()
            for p in self.pending_installed:
                if p != lower:
                    kept.append(p)
            self.pending_installed = kept^

    def drop_shaped_if_unresolved(mut self):
        self.note_sync_fallback_resolved()
        if self.has_unresolved_or_pending_fallback():
            self._clear_for_system_fallback()
        self.sync_fonts_gauge()

    def sync_fonts_gauge(mut self):
        self.pending_effects.sync_gauge = True

    def allows_system_fonts(self) -> Bool:
        if self.system_fonts:
            var enabled = self.system_fonts.value()
            if not enabled:
                return False
        var disabled_by_env = system_fonts_disabled_by_env(getenv("RUNE_SYSTEM_FONTS"))
        return not disabled_by_env

    def mark_unresolved_fallback(mut self):
        self.has_unresolved_fallback = True
        self.fallbacks.mark_unresolved_overflow()

    def note_sync_fallback_resolved(mut self):
        if (
            not self.has_unresolved_or_pending_fallback()
            and len(self.fallbacks.unresolved_chars) == 0
            and not self.fallbacks.unresolved_overflow
        ):
            return
        if len(self.fallbacks.unresolved_chars) != 0 and self.allows_system_fonts():
            _ = self.load_system_fallback_chars(self.fallbacks.unresolved_chars.copy(), None)
        var unknown = (
            self.fallbacks.unresolved_overflow
            or len(self.pending_installed) != 0
            or (self.has_unresolved_fallback and len(self.fallbacks.unresolved_chars) == 0)
        )
        if unknown:
            self.fallbacks.bump_unresolved_resolved()
            return
        var covered = False
        for id in self.font_files.family_ids():
            if Int(id.raw) >= len(self.fonts.families):
                continue
            for face in self.fonts.families[Int(id.raw)].faces:
                for ch in self.fallbacks.unresolved_chars:
                    var g = self.fonts.glyph_for(face, ch)
                    if g and g.value() != 0:
                        covered = True
                        break
                if covered:
                    break
            if covered:
                break
        if covered:
            self.fallbacks.bump_unresolved_resolved()

    def load_system_fallback_chars(
        mut self, chars: List[UInt32], locale: Optional[String]
    ) -> Bool:
        """Resolve and register CoreText fallback files for unresolved characters."""
        if not self.allows_system_fonts() or len(chars) == 0:
            return False
        var entries = self.system_preloader.preload_fallback_entries(
            chars, locale, self.system_blob_ids, UInt(16)
        )
        var added = self._register_system_entries(entries)
        var changed = False
        for id in added:
            if not _has_id(self.fallbacks.system_cjk, id):
                self.fallbacks.system_cjk.append(id)
                changed = True
        if changed:
            self.sync_cjk_fallbacks((String(""), String("")))
            self.drop_shaped_if_unresolved()
        return len(added) != 0

    def load_cjk_fallback_maybe_async(
        mut self, chars: List[UInt32], locale: Optional[String], cjk_done: Bool = False
    ) -> Bool:
        """Synchronous single-threaded port of the native CJK system-fallback dispatch entry."""
        _ = cjk_done
        return self.load_system_fallback_chars(chars, locale)

    def load_installed(mut self, slot: Tuple[String, String], list: String):
        """Load unresolved named families through the platform system-font preloader."""
        if not self.allows_system_fonts() or list in self.installed_lists:
            return
        var changed = False
        for parsed in self.parsed_lists.parse(list):
            match parsed:
                case FontFamilyName.Named(raw_name):
                    var name = String(raw_name)
                    if self.family_aliases.resolve_id(self.fonts, name):
                        continue
                    var lower = with_lowercase(name)
                    if lower in self.installed:
                        continue
                    self.installed.append(lower^)
                    var entries = self.system_preloader.preload_family_entries(
                        [name.copy()], self.system_blob_ids
                    )
                    changed = len(self._register_system_entries(entries)) != 0 or changed
                case _:
                    pass
        if len(self.installed_lists) < 512:
            self.installed_lists.append(list.copy())
        if changed:
            self.sync_cjk_fallbacks(slot)
            self.drop_shaped_if_unresolved()

    def _register_system_entries(mut self, entries: List[PreloadedSystemFont]) -> List[FamilyId]:
        var added = List[FamilyId]()
        for entry in entries:
            if self.font_files.contains_key(entry.path):
                continue
            var data = List[UInt8](entry.blob.as_bytes())
            var registered = self.fonts.register_blob(entry.blob.id(), data.copy(), None)
            self.family_aliases.record_faces(self.fonts, data, registered)
            var ids = List[FamilyId]()
            for group in registered:
                if not _has_id(ids, group.family):
                    ids.append(group.family)
                if not _has_id(added, group.family):
                    added.append(group.family)
            self.font_files.record(entry.path.copy(), ids)
        return added^

    def system_mono(mut self) -> List[String]:
        if not self.system_mono_list:
            self.system_mono_list = Optional[List[String]](List[String]())
            self.system_mono_epoch += 1
        return self.system_mono_list.value().copy()

    def check_embedded_inter_demand(
        mut self,
        g: FontGlobals,
        layout: ShapedRuns,
        text: String,
        style: TextStyle,
        spans: List[Span],
        flat_styles: List[SpanStyle],
    ):
        """Latches full-Inter demand (in `local_embedded_inter`, the per-state latch that the
        `test-hooks` build uses) when a freshly shaped `layout` has a visible cut-Inter run holding a
        character outside the `web/first` subset, or a run that fell through to another face while the
        caller explicitly names `"Inter"`. A no-op when the state has no cut Inter faces or no latch."""
        if not self.has_embedded_inter:
            return
        if not self.local_embedded_inter:
            return
        if self.local_embedded_inter.value().is_requested():
            return
        var ids = List[UInt64]()
        for b in g.inter.embedded:
            if b:
                ids.append(b.value().id())
        var system_mono_empty = (not self.system_mono_list) or len(self.system_mono_list.value()) == 0
        if layout_demands_embedded_inter(
            layout, ids, self.families, self.slot_system_mono[1], system_mono_empty, text, style, spans, flat_styles
        ):
            _ = self.local_embedded_inter.value().request()

    def _system_mono_or_empty(self) -> List[String]:
        if self.system_mono_list:
            return self.system_mono_list.value().copy()
        return List[String]()

    def sync_active_ids(mut self, slot: Tuple[String, String], g: FontGlobals):
        var full = self.faces_taken if self.isolated else g.full_faces_count()
        var lazy_faces = self.faces_taken
        var lazy_epoch = UInt64(0)
        if self.isolated:
            if self.local_lazy_pua:
                lazy_epoch = UInt64(len(self.local_lazy_pua.value().families))
        else:
            lazy_epoch = g.lazy_pua.materialized_epoch
        var shared_epoch = self.shared_fonts.mutation_epoch if self.has_shared else UInt64(0)
        var math = List[String]()
        if self.math:
            math = self.math.value().copy()
        var mono_scripts = List[String]()
        if self.mono_scripts:
            mono_scripts = self.mono_scripts.value().copy()
        self.active_ids.sync(
            ActiveSyncKey(
                slot[0],
                slot[1],
                self._system_mono_or_empty(),
                self.symbol_families.copy(),
                math^,
                mono_scripts^,
                self.family_aliases.len(),
                self.invalidation_epoch,
                shared_epoch,
                self.font_files.len(),
                0,
                self.fonts.mutation_epoch,
                self.fonts.family_count(),
                full,
                self.emoji,
                lazy_faces,
                lazy_epoch,
            )
        )

    def ensure_bundled_inter_for_weight(mut self, weight: Float32, mut g: FontGlobals) raises:
        var has_overrides = len(g.declared) != 0
        if not has_overrides and (not (weight == weight and weight - weight == 0.0) or weight <= 400.0):
            return
        if not self.has_shared:
            return
        var needed = BundledInterMask.for_weight(weight, has_overrides)
        if needed.is_empty():
            return
        if self.shared_fonts.bundled_inter_mask.contains(needed):
            return
        var missing = needed.difference(self.shared_fonts.bundled_inter_mask)
        g.inter.preinflate_bundled_inter_mask(missing, g.ids)
        _ = g.inter.register_bundled_inter_mask(self.fonts, missing, g.declared, g.ids)
        self.shared_fonts.bundled_inter_mask = self.shared_fonts.bundled_inter_mask.union(missing)
        self.shared_fonts.mutation_epoch += 1
        self.primary_traks.clear()
        self.primary_axes_cache.clear()
        self.primary_extents_cache.clear()
        self.sync_fonts_gauge()

    def primary_trak(
        mut self, slot: Tuple[String, String], family: Family, weight: Float32, italic: Bool, mut g: FontGlobals
    ) raises -> Optional[Trak]:
        self.ensure_bundled_inter_for_weight(weight, g)
        var key = fam_key(family, weight, italic)
        var hit = self.primary_traks.get(key)
        if hit:
            return hit.value().copy()
        var font = self.primary_font(slot, family, weight, italic, g)
        var trak = Optional[Trak]()
        if font:
            var f = font.take()
            var b = self.fonts.blob(f.face.blob_id)
            if b:
                trak = self.traks.font_trak(f.face.blob_id, self.fonts.blob_data[b.value()], f.face.index)
        if len(self.primary_traks) >= 256 and key not in self.primary_traks:
            self.primary_traks.clear()
        self.primary_traks[key] = trak.copy()
        return trak^

    def primary_axes(
        mut self, slot: Tuple[String, String], family: Family, weight: Float32, italic: Bool, mut g: FontGlobals
    ) raises -> List[Variation]:
        self.ensure_bundled_inter_for_weight(weight, g)
        var key = fam_key(family, weight, italic)
        var hit = self.primary_axes_cache.get(key)
        if hit:
            return hit.value().copy()
        var font = self.primary_font(slot, family, weight, italic, g)
        var axes = List[Variation]()
        if font:
            var f = font.take()
            var b = self.fonts.blob(f.face.blob_id)
            if b:
                try:
                    var r = FontRef(self.fonts.blob_data[b.value()].copy(), f.face.index)
                    axes = hidden_axes(r, weight)
                except:
                    pass
        if len(self.primary_axes_cache) >= 256 and key not in self.primary_axes_cache:
            self.primary_axes_cache.clear()
        self.primary_axes_cache[key] = axes.copy()
        return axes^

    def _extents_stamp(self, shared: UInt64) -> List[UInt64]:
        var s = List[UInt64]()
        s.append(0)
        s.append(self.fonts.mutation_epoch)
        s.append(self.invalidation_epoch)
        s.append(UInt64(self.family_aliases.len()))
        s.append(UInt64(self.font_files.len()))
        s.append(self.system_mono_epoch)
        s.append(shared)
        s.append(0)
        return s^

    def primary_extents(
        mut self, slot: Tuple[String, String], family: Family, weight: Float32, italic: Bool, mut g: FontGlobals
    ) raises -> Optional[Tuple[Float32, Float32]]:
        self.ensure_bundled_inter_for_weight(weight, g)
        if self.needs_system_mono(family, False) and not self.system_mono_list:
            _ = self.system_mono()
        match family:
            case Family.Named(list):
                self.load_installed(slot, list)
            case _:
                pass
        var shared = self.shared_fonts.mutation_epoch if self.has_shared else UInt64(0)
        var stamp = self._extents_stamp(shared)
        var sys_mono = self._system_mono_or_empty()
        var same_sys = len(sys_mono) == len(self.primary_extents_sys_mono)
        if same_sys:
            for i in range(len(sys_mono)):
                if sys_mono[i] != self.primary_extents_sys_mono[i]:
                    same_sys = False
        var same_stamp = True
        for i in range(len(stamp)):
            if stamp[i] != self.primary_extents_stamp[i]:
                same_stamp = False
        if (not same_stamp) or self.primary_extents_slots[0] != slot[0] or self.primary_extents_slots[1] != slot[1] or not same_sys:
            self.primary_extents_cache.clear()
            self.primary_extents_stamp = stamp.copy()
            self.primary_extents_slots = (slot[0], slot[1])
            self.primary_extents_sys_mono = sys_mono^
        var wb = Float32(0.0).to_bits() if weight == 0.0 else weight.to_bits()
        var key = fam_key(family, Float32.from_bits(wb), italic)
        var hit = self.primary_extents_cache.get(key)
        if hit:
            self.primary_extents_hits += 1
            return hit.value()
        self.primary_extents_misses += 1
        var extents = Optional[Tuple[Float32, Float32]]()
        var font = self.primary_font(slot, family, weight, italic, g)
        if font:
            var f = font.take()
            var b = self.fonts.blob(f.face.blob_id)
            if b:
                try:
                    var face = FontRef(self.fonts.blob_data[b.value()].copy(), f.face.index)
                    var m = face.scaled_metrics(None)
                    var upem = Float32(max(Int(m.units_per_em), 1))
                    extents = Optional[Tuple[Float32, Float32]]((m.ascent / upem, -m.descent / upem))
                except:
                    pass
        var named_pending = False
        match family:
            case Family.Named(_):
                named_pending = len(self.pending_installed) != 0
            case _:
                pass
        if not named_pending:
            if len(self.primary_extents_cache) >= 256 and key not in self.primary_extents_cache:
                self.primary_extents_cache.clear()
            self.primary_extents_cache[key] = extents
        return extents

    def primary_font(
        mut self, slot: Tuple[String, String], family: Family, weight: Float32, italic: Bool, mut g: FontGlobals
    ) raises -> Optional[MatchedFace]:
        self.ensure_bundled_inter_for_weight(weight, g)
        if self.needs_system_mono(family, False):
            _ = self.system_mono()
        match family:
            case Family.Named(list):
                self.load_installed(slot, list)
            case _:
                pass
        var ci = self._candidates(slot, family)
        var ids = List[FamilyId]()
        for name in self.cand_names[ci]:
            var id = self.family_aliases.resolve_id(self.fonts, name)
            if id:
                ids.append(id.value())
        var style = FontStyle.Italic() if italic else FontStyle.Normal()
        var attrs = Attributes(FontWidth.NORMAL(), style, FontWeight.new(weight))
        return self.fonts.first_matching_face(ids, attrs)

    def add_static_font_bytes(mut self, slot: Tuple[String, String], bytes: List[UInt8], mut g: FontGlobals) -> List[String]:
        var blob = normalize_static_font(bytes, g.ids)
        if not blob:
            return List[String]()
        return self.register_local_blob(slot, blob.take(), g)

    def add_font_bytes_inner(mut self, slot: Tuple[String, String], var bytes: List[UInt8], mut g: FontGlobals) -> List[String]:
        var arc = decode_if_woff2(bytes^, MAX_FONT_BYTES)
        if not arc:
            return List[String]()
        return self.register_local_blob(slot, FontBlob(arc.take(), g.ids), g)

    def register_local_blob(mut self, slot: Tuple[String, String], blob: FontBlob, mut g: FontGlobals) -> List[String]:
        var ids = register_blob_with(self.fonts, self.family_aliases, blob, g.declared)
        var names = List[String]()
        for id in ids:
            if not _has_id(self.fallbacks.own_families, id):
                self.fallbacks.own_families.append(id)
            var n = self.fonts.family_name(id)
            if n:
                var has = False
                for e in names:
                    if e == n.value():
                        has = True
                if not has:
                    names.append(n.value())
        if len(names) != 0:
            if self.has_shared:
                self.shared_fonts.bump_mutation_epoch()
            self.fallbacks.clear_color_family_cache()
            self.sync_cjk_fallbacks(slot)
            self.drop_shaped()
            self.sync_fonts_gauge()
        return names^

    # ------------------------------------------------------------ system_fonts / script_fallbacks stand-ins

    def _slot_family_ids(self, slot: String) -> List[FamilyId]:
        var ids = List[FamilyId]()
        for f in css_or_named(slot):
            match f:
                case FontFamilyName.Named(name):
                    var id = self.family_aliases.resolve_id(self.fonts, name)
                    if id and not _has_id(ids, id.value()):
                        ids.append(id.value())
                case _:
                    pass
        return ids^

    def _family_covers_cjk(self, id: FamilyId) -> Bool:
        var di = self.fonts.default_font(id)
        var idx = -1
        if di:
            idx = di.value()
        elif Int(id.raw) < len(self.fonts.families) and len(self.fonts.families[Int(id.raw)].faces) > 0:
            idx = 0
        if idx < 0:
            return False
        ref info = self.fonts.families[Int(id.raw)].faces[idx]
        var bi = self.fonts.blob(info.blob_id)
        if not bi:
            return False
        try:
            return face_covers_cjk(FontRef(self.fonts.blob_data[bi.value()].copy(), info.index))
        except:
            return False

    def sync_cjk_fallbacks(mut self, slot: Tuple[String, String]):
        var sans_ids = self._slot_family_ids(self.families[0])
        var mono_ids = self._slot_family_ids(self.families[1])
        var next = List[FamilyId]()
        for id in self.fallbacks.own_families:
            if not _has_id(sans_ids, id) and not _has_id(mono_ids, id) and not _has_id(next, id):
                next.append(id)
        for id in sans_ids:
            if not _has_id(mono_ids, id) and not _has_id(next, id) and self._family_covers_cjk(id):
                next.append(id)
        for id in self.fallbacks.system_cjk:
            if not (_has_id(sans_ids, id) and _has_id(mono_ids, id)) and not _has_id(next, id):
                next.append(id)
        if (
            not slot_resolves(self.fonts, self.family_aliases, slot[0]) or not slot_resolves(self.fonts, self.family_aliases, slot[1])
        ):
            var any_own = False
            for id in self.fallbacks.own_families:
                if _has_id(next, id):
                    any_own = True
            if not any_own:
                for id in self.fallbacks.own_families:
                    if not _has_id(next, id):
                        next.append(id)
        if not _ids_eq(next, self.fallbacks.cjk_families):
            self.register_cjk_fallbacks(next)
            self.fallbacks.cjk_families = next^

    def register_cjk_fallbacks(mut self, ids: List[FamilyId]):
        if self.fallbacks.cjk_register_deferred:
            self.fallbacks.cjk_register_dirty = True
            return
        self._commit_cjk_fallbacks(ids)

    def _commit_cjk_fallbacks(mut self, ids: List[FamilyId]):
        if register_cjk(self.fonts, ids):
            self.invalidation_epoch += 1

    def load_slot_fallbacks(mut self, slot: Tuple[String, String]):
        """Loads the system font a missing slot falls back to; nothing without system fonts."""
        if not self.allows_system_fonts():
            return
        if slot_resolves(self.fonts, self.family_aliases, slot[0]) and slot_resolves(
            self.fonts, self.family_aliases, slot[1]
        ):
            return
        comptime if CompilationTarget.is_macos():
            var entries = self.system_preloader.preload_family_entries(
                [String("System Font"), String(".SF NS"), String(".SF UI")],
                self.system_blob_ids,
            )
            if len(self._register_system_entries(entries)) != 0:
                self.drop_shaped_if_unresolved()
        elif CompilationTarget.is_linux():
            var names = linux_symbol_family_names()
            var entries = self.system_preloader.preload_family_entries(names, self.system_blob_ids)
            var added = self._register_system_entries(entries)
            var present = List[String]()
            var emoji = Optional[String]()
            for name in names:
                if self.family_aliases.resolve_id(self.fonts, name):
                    present.append(name.copy())
                    if "Emoji" in name:
                        emoji = name.copy()
            self.symbol_families = present^
            self.emoji = emoji^
            if len(added) != 0:
                self.drop_shaped_if_unresolved()

    # ------------------------------------------------------------ families.rs

    def emoji_family(self) -> Optional[String]:
        return self.preferred_emoji

    def set_emoji_family(mut self, family: Optional[String]) -> Bool:
        var next = normalize_emoji_family(family)
        if _opt_str_eq(self.preferred_emoji, next):
            return False
        self.apply_emoji_family(next)
        return True

    def apply_emoji_family(mut self, family: Optional[String]):
        var next = normalize_emoji_family(family)
        if _opt_str_eq(self.preferred_emoji, next):
            return
        self.preferred_emoji = next
        self.drop_shaped()

    def set_families(mut self, mut slot_sans: String, mut slot_mono: String, sans: String, mono: String) -> Bool:
        if self.families[0] == sans and self.families[1] == mono:
            return False
        self.apply_families(slot_sans, slot_mono, sans, mono)
        return True

    def apply_families(mut self, mut slot_sans: String, mut slot_mono: String, sans: String, mono: String):
        if self.families[0] == sans and self.families[1] == mono:
            return
        self.load_installed((slot_sans, slot_mono), sans)
        self.load_installed((slot_sans, slot_mono), mono)
        self.families = (sans, mono)
        slot_sans = sans
        slot_mono = mono
        self.slot_system_mono = (names_system_mono(sans), names_system_mono(mono))
        self.sync_cjk_fallbacks((slot_sans, slot_mono))
        self.load_slot_fallbacks((slot_sans, slot_mono))
        self.drop_shaped()

    def needs_system_mono(self, family: Family, has_mono_span: Bool) -> Bool:
        match family:
            case Family.SystemMono():
                return True
            case Family.Mono():
                if self.slot_system_mono[1]:
                    return True
                return False
            case Family.Sans():
                return self.slot_system_mono[0] or (has_mono_span and self.slot_system_mono[1])
            case Family.Named(list):
                return self.slot_system_mono[0] or (has_mono_span and self.slot_system_mono[1]) or named_list_uses_system_mono(list)

    def sync_external_fonts(mut self, g: FontGlobals):
        self.follow_language(g)
        _ = self.follow_script_fonts(g)
        _ = self.follow_family_features(g)

    def follow_global_epochs(mut self, last_global_epoch: UInt64, mut g: FontGlobals, slot: Tuple[String, String]) raises -> Optional[UInt64]:
        if self.isolated or last_global_epoch == g.global_epoch:
            return None
        var raw = g.global_epoch
        self.follow_language(g)
        _ = self.follow_script_fonts(g)
        _ = self.follow_family_features(g)
        _ = self.follow_lazy_pua_registration(g)
        _ = self.follow_on_demand(g)
        return Optional[UInt64](raw if (raw >> TLS_OVERRIDE_SHIFT) == 0 else UInt64(0))

    def families_behind(self, g: FontGlobals) -> Bool:
        if self.isolated:
            return self.full_faces_behind(g)
        return (
            g.chosen.epoch != self.chosen
            or self.script_fonts_behind(g)
            or self.family_features_behind(g)
            or self.full_faces_behind(g)
            or (self.lazy_pua_behind(g) and self.has_unresolved_fallback)
            or self.on_demand_behind(g)
        )

    def follow_chosen(mut self, mut slot_sans: String, mut slot_mono: String, mut g: FontGlobals) -> Bool:
        if self.isolated:
            return False
        var changed = False
        if g.chosen.epoch != self.chosen:
            self.chosen = g.chosen.epoch
            if g.chosen.has_families:
                changed = self.set_families(slot_sans, slot_mono, g.chosen.sans, g.chosen.mono) or changed
            if g.chosen.has_emoji:
                changed = self.set_emoji_family(g.chosen.emoji) or changed
        changed = self.follow_script_fonts(g) or changed
        changed = self.follow_family_features(g) or changed
        changed = self.follow_lazy_pua_registration(g) or changed
        changed = self.follow_on_demand(g) or changed
        return changed

    def _candidates(mut self, slot: Tuple[String, String], family: Family) -> Int:
        """The candidate family names for `family` under `slot` (memoised per slot strings, family and
        system monospace list; the lists are pure functions of those)."""
        var key: String
        match family:
            case Family.Sans():
                key = "s\0"
            case Family.Mono():
                key = "m\0"
            case Family.Named(list):
                key = "n\0" + list + "\0"
            case Family.SystemMono():
                key = "y\0"
        key += slot[0] + "\0" + slot[1] + "\0"
        var system = self._system_mono_or_empty()
        for n in system:
            key += n + "\0"
        var hit = self.cand_index.get(key)
        if hit:
            return hit.value()
        var cands = List[FontFamilyName]()
        match family:
            case Family.Sans():
                cands = family_list_cached(self.parsed_lists, slot[0], system, slot[0])
            case Family.Mono():
                cands = family_list_cached(self.parsed_lists, slot[1], system, slot[0])
            case Family.Named(list):
                cands = named_list_cached(self.parsed_lists, list, system)
                for f in family_list_cached(self.parsed_lists, slot[0], system, slot[0]):
                    cands.append(f.copy())
            case Family.SystemMono():
                for n in system:
                    cands.append(FontFamilyName.named(n))
                for f in family_list_cached(self.parsed_lists, slot[1], system, slot[0]):
                    cands.append(f.copy())
        if len(self.cand_lists) >= 256:
            self.cand_index.clear()
            self.cand_lists.clear()
            self.cand_names.clear()
        var at = len(self.cand_lists)
        self.cand_names.append(_named(cands))
        self.cand_lists.append(cands^)
        self.cand_index[key] = at
        return at

    def resolved_family(mut self, slot: Tuple[String, String], family: Family) -> Optional[String]:
        var ci = self._candidates(slot, family)
        for f in self.cand_lists[ci]:
            var id = Optional[FamilyId]()
            match f:
                case FontFamilyName.Named(name):
                    id = self.family_aliases.resolve_id(self.fonts, name)
                case FontFamilyName.Generic(gen):
                    var l = self.fonts.generics[gen.index()].copy()
                    if len(l) != 0:
                        id = Optional[FamilyId](l[0])
            if id:
                var n = self.fonts.family_name(id.value())
                if n:
                    return n
        return None

    # ------------------------------------------------------------ script_fonts.rs

    def set_script_fallback(mut self, script: String, family: String) -> Bool:
        var key = script
        var names = parse_script_families(family)
        var changed = False
        if len(names) == 0:
            changed = self.script_fallbacks.remove(key)
        else:
            var cur = self.script_fallbacks.get(key)
            var same = False
            if cur and len(cur.value()) == len(names):
                same = True
                for i in range(len(names)):
                    if cur.value()[i] != names[i]:
                        same = False
            if not same:
                self.script_fallbacks.insert(key, names^)
                changed = True
        if not changed:
            return False
        self.drop_shaped()
        return True

    def add_script_fallback(mut self, script: String, family: String) -> Bool:
        var names = parse_script_families(family)
        if len(names) == 0:
            return False
        var cur = self.script_fallbacks.get(script)
        var slot = List[String]()
        if cur:
            slot = cur.take()
        var before = len(slot)
        for n in names:
            var has = False
            for s in slot:
                if s == n:
                    has = True
            if not has:
                slot.append(n)
        if len(slot) == before:
            return False
        self.script_fallbacks.insert(script, slot^)
        self.drop_shaped()
        return True

    def clear_script_fallback(mut self, script: String) -> Bool:
        if not self.script_fallbacks.remove(script):
            return False
        self.drop_shaped()
        return True

    def script_fallback(self, script: String) -> List[String]:
        var r = self.script_fallbacks.get(script)
        if r:
            return r.take()
        return List[String]()

    def apply_script_fallbacks(mut self, map: ScriptFallbackMap):
        if self.script_fallbacks == map:
            return
        self.script_fallbacks = map.copy()
        self.drop_shaped()

    def script_fonts_behind(self, g: FontGlobals) -> Bool:
        return (not self.isolated) and g.chosen_scripts.epoch != self.script_fonts_epoch

    def follow_script_fonts(mut self, g: FontGlobals) -> Bool:
        if self.isolated:
            return False
        if g.chosen_scripts.epoch == self.script_fonts_epoch:
            return False
        self.script_fonts_epoch = g.chosen_scripts.epoch
        if self.script_fallbacks == g.chosen_scripts.map:
            return False
        self.script_fallbacks = g.chosen_scripts.map.copy()
        self.drop_shaped()
        return True

    # ------------------------------------------------------------ family_features.rs

    def _set_family_feature_list_inner(mut self, family: String, var feats: List[Feature]) -> Bool:
        var key = normalize_family_feature_key(family)
        if not key:
            return False
        var changed: Bool
        if len(feats) == 0:
            changed = self.family_features.remove(key.value())
        else:
            var cur = self.family_features.get(key.value())
            if cur and features_eq(cur.value(), feats):
                changed = False
            else:
                self.family_features.insert(key.value(), feats^)
                changed = True
        if not changed:
            return False
        self.family_features_hash = family_features_map_hash(self.family_features)
        self.drop_shaped()
        return True

    def set_family_features(mut self, family: String, css: String) -> Bool:
        from rune_text_types.tt_css import parse_css_features
        return self._set_family_feature_list_inner(family, parse_css_features(css))

    def set_family_feature_list(mut self, family: String, features: List[Feature]) -> Bool:
        return self._set_family_feature_list_inner(family, normalize_feature_list(features))

    def clear_family_features(mut self, family: String) -> Bool:
        return self._set_family_feature_list_inner(family, List[Feature]())

    def clear_all_family_features(mut self) -> Bool:
        if self.family_features.is_empty():
            return False
        self.family_features.clear()
        self.family_features_hash = 0
        self.drop_shaped()
        return True

    def family_features_of(self, family: String) -> List[Feature]:
        var key = normalize_family_feature_key(family)
        if not key:
            return List[Feature]()
        var r = self.family_features.get(key.value())
        if r:
            return r.take()
        return List[Feature]()

    def apply_family_features(mut self, map: FamilyFeatureMap):
        if self.family_features == map:
            return
        self.family_features = map.copy()
        self.family_features_hash = family_features_map_hash(self.family_features)
        self.drop_shaped()

    def family_features_behind(self, g: FontGlobals) -> Bool:
        return (not self.isolated) and g.chosen_features.epoch != self.family_features_epoch

    def follow_family_features(mut self, g: FontGlobals) -> Bool:
        if self.isolated:
            return False
        if g.chosen_features.epoch == self.family_features_epoch:
            return False
        self.family_features_epoch = g.chosen_features.epoch
        if self.family_features == g.chosen_features.map:
            return False
        self.family_features = g.chosen_features.map.copy()
        self.family_features_hash = family_features_map_hash(self.family_features)
        self.drop_shaped()
        return True

    def face_family_features(mut self, blob_id: UInt64, index: UInt32) -> Optional[List[Feature]]:
        if self.family_features.is_empty():
            return None
        var ck = String(Int(blob_id)) + ":" + String(Int(index))
        var hit = self.family_feature_blobs.get(ck)
        if hit:
            return hit.value().copy()
        var resolved = self._resolve_face_family_features(blob_id, index)
        if len(self.family_feature_blobs) >= MAX_BLOB_CACHE and ck not in self.family_feature_blobs:
            self.family_feature_blobs.clear()
        self.family_feature_blobs[ck] = resolved.copy()
        return resolved^

    def _resolve_face_family_features(self, blob_id: UInt64, index: UInt32) -> Optional[List[Feature]]:
        from rune_text_fonts.fonts_aliases import localized_strings
        from rune_text_fonts.collection import pick_english_or_first, to_lowercase_owned
        var b = self.fonts.blob(blob_id)
        if not b:
            return None
        try:
            var face = FontRef(self.fonts.blob_data[b.value()].copy(), index)
            var names = face.name()
            var ids = List[UInt16]()
            ids.append(16)
            ids.append(21)
            ids.append(1)
            for id in ids:
                var p = pick_english_or_first(names, id)
                if p.kind == 2:
                    var t = String(p.value.strip())
                    if len(t.as_bytes()) != 0:
                        var f = self.family_features.get(to_lowercase_owned(t))
                        if f:
                            return f.copy()
            for id in ids:
                for s in localized_strings(names, id):
                    var t = String(s.strip())
                    if len(t.as_bytes()) != 0:
                        var f = self.family_features.get(to_lowercase_owned(t))
                        if f:
                            return f.copy()
            for i in range(len(self.family_features.keys)):
                var reg_key = self.family_features.keys[i]
                var resolved = self.family_aliases.resolve_name(self.fonts, reg_key)
                if resolved != reg_key:
                    var canon = to_lowercase_owned(String(resolved.strip()))
                    for id in ids:
                        var p = pick_english_or_first(names, id)
                        if p.kind == 2 and to_lowercase_owned(String(p.value.strip())) == canon:
                            return Optional[List[Feature]](self.family_features.vals[i].copy())
        except:
            pass
        return None

    def primary_family_features_of(
        mut self, slot: Tuple[String, String], family: Family, weight: Float32, italic: Bool, mut g: FontGlobals
    ) raises -> Optional[List[Feature]]:
        if self.family_features.is_empty():
            return None
        var key = fam_key(family, weight, italic)
        var hit = self.primary_family_features.get(key)
        if hit:
            return hit.value().copy()
        var font = self.primary_font(slot, family, weight, italic, g)
        var feats = Optional[List[Feature]]()
        if font:
            var f = font.take()
            feats = self.face_family_features(f.face.blob_id, f.face.index)
        if len(self.primary_family_features) >= 256 and key not in self.primary_family_features:
            self.primary_family_features.clear()
        self.primary_family_features[key] = feats.copy()
        return feats^

    # ------------------------------------------------------------ language.rs

    def get_language(self) -> Optional[Language]:
        return self.language

    def current_language(self, g: FontGlobals) -> Optional[Language]:
        if (not self.isolated) and g.language_epoch() != self.language_epoch:
            return g.current_language()
        return self.language

    def set_language(mut self, language: Optional[Language]) -> Bool:
        if _lang_eq(self.language, language):
            return False
        self.language = language
        self.drop_shaped()
        return True

    def follow_language(mut self, g: FontGlobals):
        if self.isolated:
            return
        if g.language_epoch() == self.language_epoch:
            return
        self.language_epoch = g.language_epoch()
        _ = self.set_language(g.current_language())

    # ------------------------------------------------------------ on_demand.rs

    def on_demand_behind(self, g: FontGlobals) -> Bool:
        return (not self.isolated) and (
            g.on_demand.reg_epoch != self.on_demand_reg_epoch or g.on_demand.fallback_epoch != self.on_demand_fallback_epoch
        )

    def follow_on_demand(mut self, g: FontGlobals) -> Bool:
        if self.isolated:
            return False
        if g.on_demand.reg_epoch == self.on_demand_reg_epoch and g.on_demand.fallback_epoch == self.on_demand_fallback_epoch:
            return False
        self.on_demand_reg_epoch = g.on_demand.reg_epoch
        self.on_demand_fallback_epoch = g.on_demand.fallback_epoch
        self.drop_shaped()
        return True

    def on_demand_fallback_families(self, g: FontGlobals) -> List[String]:
        if self.local_on_demand:
            return self.local_on_demand.value().fallback_families.copy()
        if self.isolated:
            return List[String]()
        if not g.on_demand.has_fallback_families_mirror:
            return List[String]()
        return g.on_demand.state.fallback_families.copy()

    def request_on_demand_fonts(
        mut self,
        mut g: FontGlobals,
        layout: ShapedRuns,
        text: String,
        style: TextStyle,
        spans: List[Span],
        sans: List[FontFamilyName],
        mono: List[FontFamilyName],
        span_families: List[FamilyRange],
        script_families: List[FamilyRange],
        routes: List[RouteRange],
    ):
        if len(text.as_bytes()) == 0:
            return
        if self.local_on_demand:
            var local = self.local_on_demand.take()
            var unc = UncoveredList(layout.uncovered)
            var urls = collect_matching_urls(
                local, self.family_aliases, self.fonts, unc, text, style, spans, sans, mono,
                span_families, script_families, routes, self.preferred_emoji,
            )
            if not self.local_on_demand_has_fetcher:
                for u in urls:
                    local.queue_fetch(u)
            else:
                for u in urls:
                    self.local_on_demand_fetched.append(u)
            self.local_on_demand = Optional[OnDemandState](local^)
            return
        var ascii = True
        for b in text.as_bytes():
            if b >= 0x80:
                ascii = False
                break
        if self.isolated or not g.on_demand.has_idle_mirror or ((not g.on_demand.has_idle_ascii_mirror) and ascii):
            return
        var unc = UncoveredList(layout.uncovered)
        var urls = collect_matching_urls(
            g.on_demand.state, self.family_aliases, self.fonts, unc, text, style, spans, sans, mono,
            span_families, script_families, routes, self.preferred_emoji,
        )
        if len(urls) == 0:
            return
        if not g.on_demand.has_fetcher:
            for u in urls:
                g.on_demand.state.queue_fetch(u)
        if g.on_demand.apply_mirrors(False, False):
            g.bump_global_font_epoch()
        if g.on_demand.has_fetcher:
            for u in urls:
                g.on_demand.fetched.append(u)

    # ------------------------------------------------------------ full_faces.rs

    def full_faces_behind(self, g: FontGlobals) -> Bool:
        return (not self.isolated) and g.full_faces_count() > self.faces_taken

    def follow_full_faces(mut self, slot: Tuple[String, String], mut g: FontGlobals) -> Bool:
        if not self.full_faces_behind(g):
            return False
        var total = g.full_faces_count()
        var faces = List[RegisteredFace]()
        for i in range(self.faces_taken, total):
            faces.append(g.arrived.faces[i].copy())
        if len(faces) == 0:
            return False
        self.faces_taken += len(faces)
        _ = self.apply_faces_with(faces, g.declared)
        self.sync_cjk_fallbacks(slot)
        self.drop_shaped()
        self.sync_fonts_gauge()
        return True

    def swap_faces(mut self, faces: List[FontBlob], g: FontGlobals) -> List[FamilyId]:
        return self.swap_faces_with(faces, g.declared)

    def swap_faces_with(mut self, faces: List[FontBlob], declared: List[FaceWeights]) -> List[FamilyId]:
        var entries = List[RegisteredFace]()
        for b in faces:
            entries.append(RegisteredFace(b.copy(), List[String](), MODE_REPLACE))
        return self.apply_faces_with(entries, declared)

    def apply_faces_with(mut self, faces: List[RegisteredFace], declared: List[FaceWeights]) -> List[FamilyId]:
        self.fallbacks.clear_color_family_cache()
        var added = List[FamilyId]()
        for f in faces:
            var ids: List[FamilyId]
            if f.mode == MODE_REPLACE:
                ids = replace_blob_with(self.fonts, self.family_aliases, f.blob, declared)
            else:
                ids = register_blob_with(self.fonts, self.family_aliases, f.blob, declared)
            _sort_ids(ids)
            for id in ids:
                if f.mode == MODE_REPLACE:
                    var n = self.fonts.family_name(id)
                    if n and eq_ignore_ascii_case(n.value(), "Inter"):
                        self.has_embedded_inter = False
                if not _has_id(self.fallbacks.own_families, id):
                    self.fallbacks.own_families.append(id)
                if not _has_id(added, id):
                    added.append(id)
        return added^

    # ------------------------------------------------------------ lazy_pua.rs

    def lazy_pua_behind(self, g: FontGlobals) -> Bool:
        return (not self.isolated) and g.lazy_pua.reg_epoch != self.lazy_pua_reg_epoch

    def follow_lazy_pua_registration(mut self, g: FontGlobals) -> Bool:
        if self.isolated:
            return False
        var epoch = g.lazy_pua.reg_epoch
        if epoch == self.lazy_pua_reg_epoch:
            return False
        self.lazy_pua_reg_epoch = epoch
        if self.has_unresolved_fallback:
            self.drop_shaped()
            return True
        return False

    def ensure_lazy_pua_fonts(mut self, slot: Tuple[String, String], text: String, mut g: FontGlobals):
        if self.isolated:
            if not self.local_lazy_pua or not self.local_lazy_pua.value().is_pending() or not contains_pua(text):
                return
            var local = self.local_lazy_pua.take()
            var eff = step_pua_observed(local)
            self.local_lazy_pua = Optional[LazyPuaState](local^)
            if eff.kind != 2:
                return
            var names = List[String]()
            for slice in eff.slices:
                for n in self.add_static_font_bytes(slot, slice.bytes, g):
                    var has = False
                    for e in names:
                        if e == n:
                            has = True
                    if not has:
                        names.append(n)
            var local2 = self.local_lazy_pua.take()
            _ = step_materialized(local2, names)
            self.local_lazy_pua = Optional[LazyPuaState](local2^)
            return
        var pending = g.lazy_pua.pending_mirror
        var behind = self.full_faces_behind(g)
        if not pending and not (behind and g.lazy_pua.has_families_mirror):
            return
        if not contains_pua(text):
            return
        if pending:
            materialize_global(g)
        if self.full_faces_behind(g):
            _ = self.follow_full_faces(slot, g)

    def active_lazy_pua_families(self, g: FontGlobals) -> List[String]:
        if self.isolated:
            if self.local_lazy_pua:
                return self.local_lazy_pua.value().families.copy()
            return List[String]()
        if g.lazy_pua.has_families_mirror:
            return g.lazy_pua.state.families.copy()
        return List[String]()

    def matches_deferred_lazy_pua_family(mut self, lower: String, mut g: FontGlobals) -> Bool:
        if self.isolated:
            if not self.local_lazy_pua:
                return False
            var local = self.local_lazy_pua.take()
            var r = local.matches_pending_family(lower)
            self.local_lazy_pua = Optional[LazyPuaState](local^)
            return r
        var pending = g.lazy_pua.pending_mirror
        var behind_mat = self.full_faces_behind(g) and g.lazy_pua.has_families_mirror
        if not pending and not behind_mat:
            return False
        if g.lazy_pua.state.matches_pending_family(lower):
            return True
        return self.full_faces_behind(g) and g.lazy_pua.matches_materialized_family(lower)


def _sort_ids(mut ids: List[FamilyId]):
    for i in range(1, len(ids)):
        var j = i
        while j > 0 and ids[j].raw < ids[j - 1].raw:
            var t = ids[j].copy()
            ids[j] = ids[j - 1].copy()
            ids[j - 1] = t^
            j -= 1


def _apply_lazy_mirrors(mut g: FontGlobals, eff: LazyPuaEffect, added_any: Bool):
    g.lazy_pua.pending_mirror = eff.pending
    g.lazy_pua.has_families_mirror = eff.has_families
    if eff.bump_reg_epoch:
        g.lazy_pua.reg_epoch += 1
        g.bump_global_font_epoch()
    if added_any:
        g.lazy_pua.materialized_epoch += 1


def materialize_global(mut g: FontGlobals):
    if not g.lazy_pua.pending_mirror:
        return
    var eff = step_pua_observed(g.lazy_pua.state)
    if eff.kind != 2:
        return
    var collected = List[String]()
    for slice in eff.slices:
        var r = g.add_static_font_additive_checked(slice.bytes)
        if len(r[0]) == 0:
            continue
        g.lazy_pua.record_materialized_aliases(slice.bytes, r[0])
        for n in r[0]:
            var has = False
            for e in collected:
                if e == n:
                    has = True
            if not has:
                collected.append(n)
    var added_any = len(collected) != 0
    var e2 = step_materialized(g.lazy_pua.state, collected)
    if e2.kind == 1:
        _apply_lazy_mirrors(g, e2, added_any)


def complete_load(mut g: FontGlobals, url: String, var bytes: List[UInt8]) -> Bool:
    var additive = g.on_demand.state.url_uses_additive(url)
    var r: Tuple[List[String], Bool]
    if additive:
        r = g.add_font_additive_checked(bytes^)
    else:
        r = g.add_font_checked(bytes^)
    if len(r[0]) == 0:
        g.on_demand.fail_load(url)
        return False
    var fb_grew = g.on_demand.state.mark_loaded(url, r[0])
    if g.on_demand.apply_mirrors(False, fb_grew):
        g.bump_global_font_epoch()
    return r[1] or fb_grew
