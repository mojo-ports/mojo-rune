# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/measure_scope.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Process-wide and thread-local font-scope state for text measurement (`with_families`,
`with_fonts` and the `note_*` notifications).

Single-threaded port: the process-wide `FONTS` slot, its `GLOBAL_EPOCH` mirror, the `SCOPES` and
`FONTS_GENERATION` counters and the two thread-locals `OVERRIDE` and `THREAD_FONTS` are the fields
of one `MeasureScope` value that the caller owns (Mojo 1.3 has no module-level mutable state). A
guard is the saved `previous` state; `end_families` / `end_fonts` restore it, in place of `Drop`.
`full_faces::count()` and the chosen script / feature snapshots are passed in by the caller."""
from rune_text_fonts.fonts_features import FamilyFeatureMap
from rune_text_fonts.fonts_scripts import ScriptFallbackMap

comptime TOP_BIT: UInt64 = UInt64(1) << 63


@fieldwise_init
struct ScopeFonts(Copyable):
    var generation: UInt64
    var fonts_generation: UInt64
    var fonts: List[List[UInt8]]
    var families: Tuple[String, String]
    var emoji_family: Optional[String]
    var script_fallbacks: ScriptFallbackMap
    var family_features: FamilyFeatureMap
    var scope: UInt64


@fieldwise_init
struct MeasurerSnapshot(Copyable):
    var epoch: UInt64
    var fonts_generation: UInt64
    var fonts: List[List[UInt8]]
    var families: Tuple[String, String]
    var emoji_family: Optional[String]
    var script_fallbacks: ScriptFallbackMap
    var family_features: FamilyFeatureMap


@fieldwise_init
struct ActiveFonts(Copyable):
    var fonts: List[List[UInt8]]
    var families: Tuple[String, String]
    var emoji_family: Optional[String]


def _fonts_eq(a: List[List[UInt8]], b: List[List[UInt8]]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def _opt_eq(a: Optional[String], b: Optional[String]) -> Bool:
    if a and b:
        return a.value() == b.value()
    return (not a) and (not b)


def epoch_of(f: ScopeFonts) -> UInt64:
    if f.scope == 0:
        return f.generation
    return TOP_BIT | (f.scope << 32) | (f.generation & 0xFFFFFFFF)


def combine_face_epoch(base: UInt64, faces: UInt64) -> UInt64:
    """Mixes the runtime face count into `base` without colliding across scopes."""
    if base & TOP_BIT == 0:
        return (base + faces) & 0x7FFFFFFFFFFFFFFF
    return (base & 0xFFFFFFFF00000000) | ((base + faces) & 0xFFFFFFFF)


struct MeasureScope(Copyable):
    var global_slot: Optional[ScopeFonts]
    var global_epoch: UInt64
    var scopes: UInt64
    var fonts_generation_counter: UInt64
    var override_slot: Optional[ScopeFonts]
    var thread_fonts: Optional[ScopeFonts]

    def __init__(out self):
        self.global_slot = None
        self.global_epoch = 0
        self.scopes = 1
        self.fonts_generation_counter = 1
        self.override_slot = None
        self.thread_fonts = None

    def next_fonts_generation(mut self) -> UInt64:
        var g = self.fonts_generation_counter
        self.fonts_generation_counter += 1
        return g

    def _new_scope(mut self) -> UInt64:
        var s = self.scopes
        self.scopes += 1
        return s

    def has_override(self) -> Bool:
        return Bool(self.override_slot)

    # `with_global` / `with_state`: a function on the selected slot, then the epoch mirror.
    def _global_before(self) -> Optional[UInt64]:
        if self.global_slot:
            return Optional[UInt64](epoch_of(self.global_slot.value()))
        return None

    def _global_after(mut self, before: Optional[UInt64]):
        if self.global_slot:
            var after = epoch_of(self.global_slot.value())
            if (not before) or before.value() != after:
                self.global_epoch = after

    def ensure_global(mut self):
        if not self.global_slot:
            self.global_slot = Optional[ScopeFonts](self._default_fonts())

    def _default_fonts(mut self) -> ScopeFonts:
        return ScopeFonts(
            1, self.next_fonts_generation(), List[List[UInt8]](), (String("Inter"), String("ui-monospace")),
            None, ScriptFallbackMap(), FamilyFeatureMap(), 0,
        )

    def _effective_kind(self) -> Int:
        """0 override, 1 thread, 2 global."""
        if self.override_slot:
            return 0
        if self.thread_fonts:
            return 1
        return 2

    def _ensure_state(mut self):
        var k = self._effective_kind()
        if k == 0:
            return
        if k == 1:
            return
        self.ensure_global()

    def active_fonts_snapshot(self) -> ActiveFonts:
        var k = self._effective_kind()
        if k == 0:
            ref f = self.override_slot.value()
            return ActiveFonts(f.fonts.copy(), (f.families[0], f.families[1]), f.emoji_family)
        if k == 1:
            ref f = self.thread_fonts.value()
            return ActiveFonts(f.fonts.copy(), (f.families[0], f.families[1]), f.emoji_family)
        if self.global_slot:
            ref f = self.global_slot.value()
            return ActiveFonts(f.fonts.copy(), (f.families[0], f.families[1]), f.emoji_family)
        return ActiveFonts(List[List[UInt8]](), (String("Inter"), String("ui-monospace")), None)

    def scoped_font_epoch(self, faces: UInt64) -> UInt64:
        var base: UInt64
        if self.override_slot:
            base = epoch_of(self.override_slot.value())
        elif self.thread_fonts:
            base = epoch_of(self.thread_fonts.value())
        else:
            base = self.global_epoch
        return combine_face_epoch(base, faces)

    def measurer_snapshot(mut self, faces: UInt64) -> MeasurerSnapshot:
        var k = self._effective_kind()
        if k == 2:
            var before = self._global_before()
            self.ensure_global()
            self._global_after(before)
        var f: ScopeFonts
        if k == 0:
            f = self.override_slot.value().copy()
        elif k == 1:
            f = self.thread_fonts.value().copy()
        else:
            f = self.global_slot.value().copy()
        return MeasurerSnapshot(
            combine_face_epoch(epoch_of(f), faces), f.fonts_generation, f.fonts.copy(), (f.families[0], f.families[1]),
            f.emoji_family, f.script_fallbacks.copy(), f.family_features.copy(),
        )

    # ------------------------------------------------------------------ apply_fonts

    def _apply_fonts(
        mut self,
        which: Int,
        fonts: List[List[UInt8]],
        families: Tuple[String, String],
        emoji_family: Optional[String],
        script_fallbacks: ScriptFallbackMap,
        family_features: FamilyFeatureMap,
        preferred_fg: Optional[UInt64],
        new_scope_is_counter: Bool,
    ) -> UInt64:
        """`which`: 0 override, 1 thread, 2 global."""
        var cur: Optional[ScopeFonts]
        if which == 0:
            cur = self.override_slot.copy()
        elif which == 1:
            cur = self.thread_fonts.copy()
        else:
            cur = self.global_slot.copy()
        var before = Optional[UInt64]()
        if which == 2:
            before = self._global_before()
        var same_fonts = Bool(cur) and _fonts_eq(cur.value().fonts, fonts)
        if (
            same_fonts
            and cur.value().families[0] == families[0]
            and cur.value().families[1] == families[1]
            and _opt_eq(cur.value().emoji_family, emoji_family)
            and cur.value().script_fallbacks == script_fallbacks
            and cur.value().family_features == family_features
        ):
            return cur.value().fonts_generation
        var generation = UInt64(1)
        if cur:
            generation = cur.value().generation + 1
        var fonts_generation: UInt64
        if cur and same_fonts:
            fonts_generation = cur.value().fonts_generation
        elif preferred_fg:
            fonts_generation = preferred_fg.value()
        else:
            fonts_generation = self.next_fonts_generation()
        var scope: UInt64
        if cur:
            scope = cur.value().scope
        elif new_scope_is_counter:
            scope = self._new_scope()
        else:
            scope = 0
        var next = ScopeFonts(
            generation, fonts_generation, fonts.copy(), (families[0], families[1]), emoji_family,
            script_fallbacks.copy(), family_features.copy(), scope,
        )
        if which == 0:
            self.override_slot = Optional[ScopeFonts](next^)
        elif which == 1:
            self.thread_fonts = Optional[ScopeFonts](next^)
        else:
            self.global_slot = Optional[ScopeFonts](next^)
            self._global_after(before)
        return fonts_generation

    def note_fonts(
        mut self,
        fonts: List[List[UInt8]],
        families: Tuple[String, String],
        chosen_scripts: ScriptFallbackMap,
        chosen_features: FamilyFeatureMap,
    ):
        self.note_fonts_with_emoji(fonts, families, None, chosen_scripts, chosen_features)

    def note_fonts_with_emoji(
        mut self,
        fonts: List[List[UInt8]],
        families: Tuple[String, String],
        emoji_family: Optional[String],
        script_fallbacks: ScriptFallbackMap,
        family_features: FamilyFeatureMap,
    ):
        if self.override_slot:
            _ = self._apply_fonts(0, fonts, families, emoji_family, script_fallbacks, family_features, None, False)
            return
        var global_fg = self._apply_fonts(2, fonts, families, emoji_family, script_fallbacks, family_features, None, False)
        _ = self._apply_fonts(
            1, fonts, families, emoji_family, script_fallbacks, family_features, Optional[UInt64](global_fg), True
        )

    # ------------------------------------------------------------------ single-field notes

    def _bump_families(mut self, which: Int, sans: String, mono: String, create: Bool):
        if which == 2:
            var before = self._global_before()
            if not self.global_slot:
                return
            if self.global_slot.value().families[0] != sans or self.global_slot.value().families[1] != mono:
                self.global_slot.value().generation += 1
                self.global_slot.value().families = (sans, mono)
            self._global_after(before)
            return
        if which == 0:
            if not self.override_slot:
                return
            if self.override_slot.value().families[0] != sans or self.override_slot.value().families[1] != mono:
                self.override_slot.value().generation += 1
                self.override_slot.value().families = (sans, mono)
            return
        if not self.thread_fonts:
            return
        if self.thread_fonts.value().families[0] != sans or self.thread_fonts.value().families[1] != mono:
            self.thread_fonts.value().generation += 1
            self.thread_fonts.value().families = (sans, mono)

    def note_families(mut self, sans: String, mono: String):
        if self.override_slot:
            self._bump_families(0, sans, mono, False)
            return
        self._bump_families(1, sans, mono, False)
        self._bump_families(2, sans, mono, False)

    def _set_emoji(mut self, which: Int, emoji_family: Optional[String], ensure: Bool):
        if which == 2:
            var before = self._global_before()
            if ensure:
                self.ensure_global()
            if not self.global_slot:
                return
            if not _opt_eq(self.global_slot.value().emoji_family, emoji_family):
                self.global_slot.value().generation += 1
                self.global_slot.value().emoji_family = emoji_family
            self._global_after(before)
            return
        if which == 0:
            if not self.override_slot:
                return
            if not _opt_eq(self.override_slot.value().emoji_family, emoji_family):
                self.override_slot.value().generation += 1
                self.override_slot.value().emoji_family = emoji_family
            return
        if not self.thread_fonts:
            return
        if not _opt_eq(self.thread_fonts.value().emoji_family, emoji_family):
            self.thread_fonts.value().generation += 1
            self.thread_fonts.value().emoji_family = emoji_family

    def note_emoji_family(mut self, emoji_family: Optional[String]):
        if self.override_slot:
            self._set_emoji(0, emoji_family, False)
            return
        self._set_emoji(1, emoji_family, False)
        self._set_emoji(2, emoji_family, True)

    def _set_scripts(mut self, which: Int, map: ScriptFallbackMap, ensure: Bool):
        if which == 2:
            var before = self._global_before()
            if ensure:
                self.ensure_global()
            if not self.global_slot:
                return
            if self.global_slot.value().script_fallbacks != map:
                self.global_slot.value().generation += 1
                self.global_slot.value().script_fallbacks = map.copy()
            self._global_after(before)
            return
        if which == 0:
            if not self.override_slot:
                return
            if self.override_slot.value().script_fallbacks != map:
                self.override_slot.value().generation += 1
                self.override_slot.value().script_fallbacks = map.copy()
            return
        if not self.thread_fonts:
            return
        if self.thread_fonts.value().script_fallbacks != map:
            self.thread_fonts.value().generation += 1
            self.thread_fonts.value().script_fallbacks = map.copy()

    def note_script_fallbacks(mut self, map: ScriptFallbackMap):
        if self.override_slot:
            self._set_scripts(0, map, False)
            return
        self._set_scripts(1, map, False)
        self._set_scripts(2, map, True)

    def _set_features(mut self, which: Int, map: FamilyFeatureMap, ensure: Bool):
        if which == 2:
            var before = self._global_before()
            if ensure:
                self.ensure_global()
            if not self.global_slot:
                return
            if self.global_slot.value().family_features != map:
                self.global_slot.value().generation += 1
                self.global_slot.value().family_features = map.copy()
            self._global_after(before)
            return
        if which == 0:
            if not self.override_slot:
                return
            if self.override_slot.value().family_features != map:
                self.override_slot.value().generation += 1
                self.override_slot.value().family_features = map.copy()
            return
        if not self.thread_fonts:
            return
        if self.thread_fonts.value().family_features != map:
            self.thread_fonts.value().generation += 1
            self.thread_fonts.value().family_features = map.copy()

    def note_family_features(mut self, map: FamilyFeatureMap):
        if self.override_slot:
            self._set_features(0, map, False)
            return
        self._set_features(1, map, False)
        self._set_features(2, map, True)

    # ------------------------------------------------------------------ guards

    def with_families(mut self, sans: String, mono: String) -> Optional[ScopeFonts]:
        """Starts a family override; returns the `previous` override to give to `end_scope`."""
        var scope = self._new_scope()
        var f: ScopeFonts
        var k = self._effective_kind()
        if k == 0:
            f = self.override_slot.value().copy()
        elif k == 1:
            f = self.thread_fonts.value().copy()
        else:
            var before = self._global_before()
            self.ensure_global()
            self._global_after(before)
            f = self.global_slot.value().copy()
        var seeded = ScopeFonts(
            f.generation + 1, f.fonts_generation, f.fonts.copy(), (sans, mono), f.emoji_family,
            f.script_fallbacks.copy(), f.family_features.copy(), scope,
        )
        var previous = self.override_slot.copy()
        self.override_slot = Optional[ScopeFonts](seeded^)
        return previous^

    def with_fonts(mut self, fonts: List[List[UInt8]], families: Tuple[String, String]) -> Optional[ScopeFonts]:
        var scope = self._new_scope()
        var k = self._effective_kind()
        var fonts_generation: UInt64
        var cur = Optional[ScopeFonts]()
        if k == 0:
            cur = self.override_slot.copy()
        elif k == 1:
            cur = self.thread_fonts.copy()
        else:
            cur = self.global_slot.copy()
        if cur and _fonts_eq(cur.value().fonts, fonts):
            fonts_generation = cur.value().fonts_generation
        else:
            fonts_generation = self.next_fonts_generation()
        var seeded = ScopeFonts(
            1, fonts_generation, fonts.copy(), (families[0], families[1]), None, ScriptFallbackMap(),
            FamilyFeatureMap(), scope,
        )
        var previous = self.override_slot.copy()
        self.override_slot = Optional[ScopeFonts](seeded^)
        return previous^

    def end_scope(mut self, var previous: Optional[ScopeFonts]):
        """The guard's `Drop`: restores what was in force before it."""
        self.override_slot = previous^
