# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/segmenter.rs (`win32_state`)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Explicit per-language load state machine of Windows' lazy `icu.dll` segmenter.

Pure logic, compiled on every target upstream so its transitions are tested everywhere; ported for
those tests (the Windows backend itself has no Mojo target). Deviation: single-threaded plain
bytes instead of atomics, so `LangLoadTable` has no compare-exchange loops."""

comptime LANG_COUNT = 5


enum ComplexLang(Copyable, ImplicitlyCopyable, Equatable):
    case Th
    case Lo
    case Km
    case My
    case Ja

    def index(self) -> Int:
        if self == ComplexLang.Th:
            return 0
        if self == ComplexLang.Lo:
            return 1
        if self == ComplexLang.Km:
            return 2
        if self == ComplexLang.My:
            return 3
        return 4

    @staticmethod
    def from_index(i: Int) -> ComplexLang:
        if i == 0:
            return ComplexLang.Th
        if i == 1:
            return ComplexLang.Lo
        if i == 2:
            return ComplexLang.Km
        if i == 3:
            return ComplexLang.My
        return ComplexLang.Ja

    def bit(self) -> UInt8:
        return UInt8(1) << UInt8(self.index())

    @staticmethod
    def from_language(language: String) -> Optional[ComplexLang]:
        if language == "th":
            return Optional[ComplexLang](ComplexLang.Th)
        if language == "lo":
            return Optional[ComplexLang](ComplexLang.Lo)
        if language == "km":
            return Optional[ComplexLang](ComplexLang.Km)
        if language == "my":
            return Optional[ComplexLang](ComplexLang.My)
        if language == "ja":
            return Optional[ComplexLang](ComplexLang.Ja)
        return None

    def locale(self) -> String:
        if self == ComplexLang.Th:
            return "th"
        if self == ComplexLang.Lo:
            return "lo"
        if self == ComplexLang.Km:
            return "km"
        if self == ComplexLang.My:
            return "my"
        return "ja"

    def sample(self) -> String:
        if self == ComplexLang.Th:
            return "\u0E20\u0E32\u0E29\u0E32\u0E44\u0E17\u0E22"
        if self == ComplexLang.Lo:
            return "\u0E9E\u0EB2\u0EAA\u0EB2"
        if self == ComplexLang.Km:
            return "\u1797\u17B6\u179F\u17B6"
        if self == ComplexLang.My:
            return "\u1018\u102C\u101E\u102C"
        return "\u65E5\u672C\u8A9E"

    def task_name(self) -> String:
        return "icu-warm-" + self.locale()


enum LangLoadState(Copyable, ImplicitlyCopyable, Equatable):
    case Unloaded
    case Warming
    case Ready
    case Unavailable

    def to_u8(self) -> UInt8:
        if self == LangLoadState.Unloaded:
            return 0
        if self == LangLoadState.Warming:
            return 1
        if self == LangLoadState.Ready:
            return 2
        return 3

    @staticmethod
    def from_u8(raw: UInt8) -> LangLoadState:
        if raw == 0:
            return LangLoadState.Unloaded
        if raw == 1:
            return LangLoadState.Warming
        if raw == 2:
            return LangLoadState.Ready
        return LangLoadState.Unavailable


enum LangLoadEvent(Copyable, ImplicitlyCopyable, Equatable):
    case Encountered
    case SpawnFailed
    case WarmSucceeded
    case WarmFailed


enum LangLoadEffect(Copyable, ImplicitlyCopyable, Equatable):
    case UseIcu
    case Fallback
    case SpawnWarmAndFallback


def step_lang_load(mut state: LangLoadState, event: LangLoadEvent) -> LangLoadEffect:
    if state == LangLoadState.Unloaded and event == LangLoadEvent.Encountered:
        state = LangLoadState.Warming
        return LangLoadEffect.SpawnWarmAndFallback
    if state == LangLoadState.Warming and event == LangLoadEvent.SpawnFailed:
        state = LangLoadState.Unloaded
        return LangLoadEffect.Fallback
    if state == LangLoadState.Warming and event == LangLoadEvent.WarmSucceeded:
        state = LangLoadState.Ready
        return LangLoadEffect.UseIcu
    if state == LangLoadState.Warming and event == LangLoadEvent.WarmFailed:
        state = LangLoadState.Unavailable
        return LangLoadEffect.Fallback
    if state == LangLoadState.Ready:
        return LangLoadEffect.UseIcu
    return LangLoadEffect.Fallback


struct LangLoadTable(Movable):
    var slots: List[UInt8]
    var launch_gate: UInt8

    comptime GATE_OPEN: UInt8 = 1 << 7
    comptime PENDING_MASK: UInt8 = (1 << LANG_COUNT) - 1

    def __init__(out self):
        self.slots = List[UInt8](length=LANG_COUNT, fill=0)
        self.launch_gate = 0

    def state(self, lang: ComplexLang) -> LangLoadState:
        return LangLoadState.from_u8(self.slots[lang.index()])

    def pending_mask(self) -> UInt8:
        return self.launch_gate & Self.PENDING_MASK

    def transition(mut self, lang: ComplexLang, event: LangLoadEvent) -> LangLoadEffect:
        var cur = LangLoadState.from_u8(self.slots[lang.index()])
        var next = cur
        var effect = step_lang_load(next, event)
        self.slots[lang.index()] = next.to_u8()
        return effect

    def encounter(mut self, lang: ComplexLang) -> LangLoadEffect:
        var cur = LangLoadState.from_u8(self.slots[lang.index()])
        if cur == LangLoadState.Ready:
            return LangLoadEffect.UseIcu
        if cur == LangLoadState.Warming or cur == LangLoadState.Unavailable:
            return LangLoadEffect.Fallback
        var bit = lang.bit()
        if (self.launch_gate & Self.GATE_OPEN) != 0:
            return self.transition(lang, LangLoadEvent.Encountered)
        if (self.launch_gate & bit) != 0:
            return LangLoadEffect.Fallback
        self.launch_gate |= bit
        return LangLoadEffect.Fallback

    def mark_first_frame_presented(mut self) -> UInt8:
        if (self.launch_gate & Self.GATE_OPEN) != 0:
            return 0
        var pending = self.launch_gate & Self.PENDING_MASK
        self.launch_gate = Self.GATE_OPEN
        return pending
