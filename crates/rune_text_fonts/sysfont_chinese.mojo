# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/{chinese,apple_names}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

comptime MAX_LOCALES = 8
comptime MAX_CASCADE = 64


def cjk_candidates(family: String, locale: Optional[String]) -> List[String]:
    var language = locale.or_else("")
    var traditional_family = "TC" in family or "HK" in family or "MO" in family
    var traditional_locale = "Hant" in language or "TW" in language or "HK" in language or "MO" in language
    if traditional_family or traditional_locale:
        return ["Heiti TC", "Heiti SC", "Hiragino Sans GB"]
    return ["Hiragino Sans GB", "Heiti SC", "Heiti TC"]


@fieldwise_init
struct _Family(Copyable):
    var first: String
    var files: Optional[List[String]]


@fieldwise_init
struct _Cascade[F: Copyable & Deinitable](Copyable):
    var locale: Optional[String]
    var fonts: List[Self.F]


struct ChineseFallbacks[F: Copyable & Deinitable](Movable):
    """Caches CoreText's Chinese replacement families and locale cascades."""

    var _families: List[_Family]
    var _cascades: List[_Cascade[Self.F]]

    def __init__(out self):
        self._families = []
        self._cascades = []

    def is_empty(self) -> Bool:
        return self._families.capacity() == 0 and self._cascades.capacity() == 0

    def cached_family(self, candidates: List[String]) -> Optional[Optional[List[String]]]:
        if not candidates:
            return None
        for family in self._families:
            if family.first == candidates[0]:
                return Optional[Optional[List[String]]](family.files.copy())
        return None

    def store_family(mut self, candidates: List[String], var chosen: Optional[List[String]]):
        if not candidates:
            return
        for family in self._families:
            if family.first == candidates[0]:
                return
        self._families.append(_Family(candidates[0].copy(), chosen^))

    def family[S: AnyType](
        mut self,
        candidates: List[String],
        mut state: S,
        files_of: def(mut S, String) thin -> List[String],
    ) -> Optional[List[String]]:
        if not candidates:
            return None
        var cached = self.cached_family(candidates)
        if cached:
            return cached.value().copy()
        for name in candidates:
            var files = files_of(state, name.copy())
            if files:
                self.store_family(candidates, files.copy())
                return files^
        self.store_family(candidates, None)
        return None

    def cached_cascade(self, locale: Optional[String]) -> Optional[List[Self.F]]:
        for entry in self._cascades:
            if entry.locale == locale:
                return entry.fonts.copy()
        return None

    def store_cascade(mut self, locale: Optional[String], var fonts: List[Self.F]) -> List[Self.F]:
        var cached = self.cached_cascade(locale)
        if cached:
            return cached.value().copy()
        while len(fonts) > MAX_CASCADE:
            _ = fonts.pop()
        if len(self._cascades) == MAX_LOCALES:
            _ = self._cascades.pop(0)
        self._cascades.append(_Cascade[Self.F](locale.copy(), fonts.copy()))
        return fonts^

    def cascade[S: AnyType](
        mut self,
        locale: Optional[String],
        mut state: S,
        build: def(mut S) thin -> List[Self.F],
    ) -> List[Self.F]:
        var cached = self.cached_cascade(locale)
        if cached:
            return cached.value().copy()
        return self.store_cascade(locale, build(state))
