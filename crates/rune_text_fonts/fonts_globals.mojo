# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/families.rs, crates/rune-text-fonts/src/fonts/full_faces.rs, crates/rune-text-fonts/src/fonts/language.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Every process-wide and thread-local registry the fonts layer keeps, as one explicit value.

Upstream keeps these in `static` atomics, mutexes and `thread_local!`s: the global font epoch
(`families::GLOBAL_FONT_EPOCH`), the chosen families / emoji (`families::CHOSEN`), script fonts
(`script_fonts::CHOSEN_SCRIPTS`), family features (`family_features::CHOSEN_FAMILY_FEATURES`),
the chosen language (`language::CHOSEN`), the arrived-face registry (`full_faces::ARRIVED`), the
on-demand registry, the lazy PUA registry, the declared face weights and the bundled-Inter cache.
Mojo 1.3 has no module-level mutable state and this port is single-threaded, so a `FontGlobals`
is created once and passed (`mut`) to the functions that read or write them. The thread-local
`ThreadLanguageGuard` override is `LanguageOverride`: while `local_active`, `language_epoch` and
`chosen_language` come from the local fields."""
from rune_text_types.tt_locale import Language, language_parse
from rune_text_fonts.collection import FamilyId
from rune_text_types.engine_types import Feature
from rune_text_fonts.fonts_blob import BlobIds, FontBlob
from rune_text_fonts.fonts_default import InterCache
from rune_text_fonts.fonts_aliases import peek_family_names
from rune_text_fonts.fonts_features import FamilyFeatureMap
from rune_text_fonts.fonts_lazy_pua import GlobalLazyPua
from rune_text_fonts.fonts_on_demand import GlobalOnDemand
from rune_text_fonts.fonts_scripts import ScriptFallbackMap, normalize_emoji_family
from rune_text_fonts.fonts_weights import FaceWeights
from rune_text_fonts.fonts_aliases import probe_faces_meta
from rune_font.sfnt import face_count
from rune_text_fonts.woff2_decode import MAX_WOFF2_DECOMPRESSED_BYTES, decode_if_woff2
from rune_text_fonts.fonts_util import eq_ignore_ascii_case

comptime TLS_OVERRIDE_SHIFT = 48
comptime EPOCH_MASK = (UInt64(1) << 48) - 1
comptime MAX_FONT_BYTES = 64 * 1024 * 1024
comptime LOCAL_EPOCH_BIT = UInt64(1) << 63

comptime MODE_REPLACE = 0
comptime MODE_ADDITIVE = 1


def next_epoch_low(cur: UInt64) -> UInt64:
    """Advances the low 48-bit epoch, skipping `0` on wrap (`0` is the dirty sentinel)."""
    var next = ((cur & EPOCH_MASK) + 1) & EPOCH_MASK
    return UInt64(1) if next == 0 else next


@fieldwise_init
struct RegisteredFace(Copyable):
    var blob: FontBlob
    var families: List[String]
    var mode: Int


def push_unique(mut names: List[String], extra: List[String]):
    for n in extra:
        var has = False
        for e in names:
            if e == n:
                has = True
                break
        if not has:
            names.append(n)


def extract_families(bytes: List[UInt8]) -> List[String]:
    """Family names of every registerable face, deduplicated ASCII case-insensitively."""
    var families = List[String]()
    var t = probe_faces_meta(bytes)
    if not t:
        return families^
    for target in t.take():
        var has = False
        for e in families:
            if eq_ignore_ascii_case(e, target.family):
                has = True
                break
        if not has:
            families.append(target.family)
    return families^


struct Registry(Copyable):
    """`full_faces::Registry`: runtime-arrived faces, append-only. Duplicate detection is by
    exact byte equality (upstream adds a SipHash accelerator that cannot change the outcome)."""

    var faces: List[RegisteredFace]

    def __init__(out self):
        self.faces = List[RegisteredFace]()

    def find_same(self, bytes: List[UInt8]) -> Int:
        for i in range(len(self.faces)):
            if len(self.faces[i].blob.data) == len(bytes) and self.faces[i].blob.data == bytes:
                return i
        return -1

    def add_sfnt(mut self, var raw: List[UInt8], mode: Int, mut ids: BlobIds) -> Tuple[List[String], Bool]:
        """`register_sfnt_into`: `(family names, newly registered)`."""
        try:
            _ = face_count(raw)
        except:
            return (List[String](), False)
        var at = self.find_same(raw)
        if at >= 0:
            return (self.faces[at].families.copy(), False)
        var families = extract_families(raw)
        if len(families) == 0:
            return (List[String](), False)
        self.faces.append(RegisteredFace(FontBlob(raw^, ids), families.copy(), mode))
        return (families^, True)


def _decode_owned_sfnt(var raw: List[UInt8], max_bytes: Int, mut ids: BlobIds) -> Optional[FontBlob]:
    if len(raw) == 0 or len(raw) > max_bytes:
        return None
    var sfnt = decode_if_woff2(raw^, max_bytes)
    if not sfnt:
        return None
    return Optional[FontBlob](FontBlob(sfnt.take(), ids))


struct ChosenFamilies(Copyable):
    var epoch: UInt64
    var has_families: Bool
    var sans: String
    var mono: String
    var has_emoji: Bool
    var emoji: Optional[String]

    def __init__(out self):
        self.epoch = 0
        self.has_families = False
        self.sans = String("")
        self.mono = String("")
        self.has_emoji = False
        self.emoji = None


struct ChosenScripts(Copyable):
    var epoch: UInt64
    var map: ScriptFallbackMap

    def __init__(out self):
        self.epoch = 0
        self.map = ScriptFallbackMap()


struct ChosenFeatures(Copyable):
    var epoch: UInt64
    var map: FamilyFeatureMap

    def __init__(out self):
        self.epoch = 0
        self.map = FamilyFeatureMap()


struct FontGlobals(Copyable):
    var ids: BlobIds
    var declared: List[FaceWeights]
    var global_epoch: UInt64
    var chosen: ChosenFamilies
    var chosen_scripts: ChosenScripts
    var chosen_features: ChosenFeatures
    # language.rs: process-wide choice and the thread-local override.
    var language_epoch_global: UInt64
    var language_chosen: Optional[Language]
    var local_active: Bool
    var local_epoch: UInt64
    var local_chosen: Optional[Language]
    var arrived: Registry
    var on_demand: GlobalOnDemand
    var lazy_pua: GlobalLazyPua
    var inter: InterCache

    def __init__(out self, assets_dir: String):
        self.ids = BlobIds()
        self.declared = List[FaceWeights]()
        self.global_epoch = 1
        self.chosen = ChosenFamilies()
        self.chosen_scripts = ChosenScripts()
        self.chosen_features = ChosenFeatures()
        self.language_epoch_global = 0
        self.language_chosen = None
        self.local_active = False
        self.local_epoch = 0
        self.local_chosen = None
        self.arrived = Registry()
        self.on_demand = GlobalOnDemand()
        self.lazy_pua = GlobalLazyPua()
        self.inter = InterCache(assets_dir)

    # -- families.rs epoch
    def bump_global_font_epoch(mut self):
        self.global_epoch = (self.global_epoch & ~EPOCH_MASK) | next_epoch_low(self.global_epoch)

    def enter_tls_font_override(mut self):
        var count = Int((self.global_epoch >> 48) & 0xFFFF)
        count = min(count + 1, 0xFFFF)
        self.global_epoch = (UInt64(count) << 48) | (self.global_epoch & EPOCH_MASK)

    def exit_tls_font_override(mut self):
        var count = Int((self.global_epoch >> 48) & 0xFFFF)
        var next_count = 0xFFFF if count == 0xFFFF else max(count - 1, 0)
        self.global_epoch = (UInt64(next_count) << 48) | next_epoch_low(self.global_epoch)

    def tls_font_override_count(self) -> Int:
        return Int(self.global_epoch >> 48)

    # -- families.rs choose_*
    def choose_families(mut self, sans: String, mono: String):
        if (not self.chosen.has_families) or self.chosen.sans != sans or self.chosen.mono != mono:
            self.chosen.epoch += 1
            self.chosen.has_families = True
            self.chosen.sans = sans
            self.chosen.mono = mono

    def choose_emoji_family(mut self, family: Optional[String]):
        var next = normalize_emoji_family(family)
        var same = False
        if self.chosen.has_emoji:
            if self.chosen.emoji and next:
                same = self.chosen.emoji.value() == next.value()
            else:
                same = (not self.chosen.emoji) and (not next)
        if not same:
            self.chosen.epoch += 1
            self.chosen.has_emoji = True
            self.chosen.emoji = next

    # -- script_fonts.rs
    def choose_script_fallbacks(mut self, var map: ScriptFallbackMap):
        if self.chosen_scripts.map == map:
            return
        self.chosen_scripts.epoch += 1
        self.chosen_scripts.map = map^
        self.bump_global_font_epoch()

    def choose_script_fallback(mut self, script_tag: String, family: Optional[String]):
        from rune_text_fonts.fonts_scripts import parse_script_families
        var names = List[String]()
        if family:
            names = parse_script_families(family.value())
        var changed = False
        if len(names) == 0:
            changed = self.chosen_scripts.map.remove(script_tag)
        else:
            var cur = self.chosen_scripts.map.get(script_tag)
            var same = False
            if cur:
                same = len(cur.value()) == len(names)
                if same:
                    for i in range(len(names)):
                        if cur.value()[i] != names[i]:
                            same = False
            if not same:
                self.chosen_scripts.map.insert(script_tag, names^)
                changed = True
        if changed:
            self.chosen_scripts.epoch += 1
            self.bump_global_font_epoch()

    # -- family_features.rs
    def choose_all_family_features(mut self, var map: FamilyFeatureMap):
        if self.chosen_features.map == map:
            return
        self.chosen_features.epoch += 1
        self.chosen_features.map = map^
        self.bump_global_font_epoch()

    def choose_family_feature_list(mut self, family: String, features: List[Feature]):
        from rune_text_fonts.fonts_features import normalize_family_feature_key, normalize_feature_list, features_eq
        var key = normalize_family_feature_key(family)
        if not key:
            return
        var feats = normalize_feature_list(features)
        var changed = False
        if len(feats) == 0:
            changed = self.chosen_features.map.remove(key.value())
        else:
            var cur = self.chosen_features.map.get(key.value())
            if cur and features_eq(cur.value(), feats):
                changed = False
            else:
                self.chosen_features.map.insert(key.value(), feats^)
                changed = True
        if changed:
            self.chosen_features.epoch += 1
            self.bump_global_font_epoch()

    # -- language.rs
    def set_language(mut self, tag: Optional[String]):
        var language = Optional[Language]()
        if tag:
            language = language_parse(tag.value())
        if not _lang_opt_eq(self.language_chosen, language):
            self.language_chosen = language
            self.language_epoch_global += 1
            self.bump_global_font_epoch()

    def language_epoch(self) -> UInt64:
        if self.local_active:
            return LOCAL_EPOCH_BIT | self.local_epoch
        return self.language_epoch_global

    def current_language(self) -> Optional[Language]:
        if self.local_active:
            return self.local_chosen
        return self.language_chosen

    def chosen_tag(self) -> Optional[String]:
        var l = self.current_language()
        if l:
            return Optional[String](l.value().as_str())
        return None

    def thread_language_guard_new(mut self) -> Tuple[Bool, Optional[Language]]:
        """Installs the thread-local override (initially `None`); returns the previous
        `(active, chosen)` to hand back to `thread_language_guard_drop`."""
        self.enter_tls_font_override()
        var prev = (self.local_active, self.local_chosen)
        self.local_active = True
        self.local_epoch += 1
        self.local_chosen = None
        return prev^

    def thread_language_guard_set(mut self, tag: Optional[String]):
        var language = Optional[Language]()
        if tag:
            language = language_parse(tag.value())
        if not _lang_opt_eq(self.local_chosen, language):
            self.local_chosen = language
            self.local_epoch += 1

    def thread_language_guard_drop(mut self, prev: Tuple[Bool, Optional[Language]]):
        self.local_active = prev[0]
        self.local_chosen = prev[1]
        if prev[0]:
            self.local_epoch += 1
        self.exit_tls_font_override()

    # -- full_faces.rs process-wide entry points
    def full_faces_count(self) -> Int:
        return len(self.arrived.faces)

    def add_font_checked(mut self, var bytes: List[UInt8]) -> Tuple[List[String], Bool]:
        return self._add_font(bytes^, MODE_REPLACE)

    def add_font_additive_checked(mut self, var bytes: List[UInt8]) -> Tuple[List[String], Bool]:
        return self._add_font(bytes^, MODE_ADDITIVE)

    def add_font(mut self, var bytes: List[UInt8]) -> List[String]:
        return self.add_font_checked(bytes^)[0].copy()

    def _add_font(mut self, var bytes: List[UInt8], mode: Int) -> Tuple[List[String], Bool]:
        var decoded = decode_if_woff2(bytes^, MAX_FONT_BYTES)
        if not decoded:
            return (List[String](), False)
        return self.arrived.add_sfnt(decoded.take(), mode, self.ids)

    def add_static_font_checked(mut self, bytes: List[UInt8]) -> Tuple[List[String], Bool]:
        return self._add_static(bytes, MODE_REPLACE)

    def add_static_font_additive_checked(mut self, bytes: List[UInt8]) -> Tuple[List[String], Bool]:
        return self._add_static(bytes, MODE_ADDITIVE)

    def add_static_font(mut self, bytes: List[UInt8]) -> List[String]:
        return self.add_static_font_checked(bytes)[0].copy()

    def _add_static(mut self, bytes: List[UInt8], mode: Int) -> Tuple[List[String], Bool]:
        if len(bytes) == 0 or len(bytes) > MAX_FONT_BYTES:
            return (List[String](), False)
        var decoded = decode_if_woff2(bytes.copy(), MAX_FONT_BYTES)
        if not decoded:
            return (List[String](), False)
        return self.arrived.add_sfnt(decoded.take(), mode, self.ids)

    def arrive_one(mut self, var raw: List[UInt8]) -> Tuple[List[String], Bool]:
        var blob = _decode_owned_sfnt(raw^, MAX_FONT_BYTES, self.ids)
        if not blob:
            return (List[String](), False)
        var data = blob.take().data.copy()
        return self.arrived.add_sfnt(data^, MODE_REPLACE, self.ids)

    def arrive(mut self, var faces: List[List[UInt8]]) -> List[String]:
        """Hands over a batch of faces: each is decoded and validated in turn and the whole batch
        is published together. Returns the deduplicated family names across the batch."""
        var staged = List[RegisteredFace]()
        var names = List[String]()
        for raw in faces:
            var blob = _decode_owned_sfnt(raw.copy(), MAX_FONT_BYTES, self.ids)
            if not blob:
                continue
            var b = blob.take()
            try:
                _ = face_count(b.data)
            except:
                continue
            var at = self.arrived.find_same(b.data)
            if at >= 0:
                push_unique(names, self.arrived.faces[at].families)
                continue
            var dup = -1
            for i in range(len(staged)):
                if staged[i].blob.data == b.data:
                    dup = i
                    break
            if dup >= 0:
                push_unique(names, staged[dup].families)
                continue
            var families = extract_families(b.data)
            if len(families) == 0:
                continue
            push_unique(names, families)
            staged.append(RegisteredFace(b^, families^, MODE_REPLACE))
        for s in staged:
            self.arrived.faces.append(s.copy())
        return names^


def _lang_opt_eq(a: Optional[Language], b: Optional[Language]) -> Bool:
    if a and b:
        return a.value() == b.value()
    return (not a) and (not b)
