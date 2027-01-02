# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/locale.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Matching preferred languages to supported locales (`negotiate`).

Port notes: only the native (non `wasm32`) path is ported; upstream's `web_intl` variant is not. The
`NegotiateTag` trait has one implementor (`ParsedTag`), so the helpers take a `ParsedTag` directly.
The Rust closures `find(&|t| ...)` of the eight ranked passes become `_pass_matches(pass, t, source)`.
`Cow` becomes a plain `String`. `preferred` and `supported` are `List[String]`.
"""

from rune_i18n.cldr.mod import ParsedTag, parse_maximized_tag
from rune_i18n.cldr.types import Region, Script


def normalize_tag_sep(tag: String) -> String:
    """Replaces `_` with `-`."""
    return tag.replace("_", "-")


def _is_norwegian_str(language: String) -> Bool:
    return language == "no" or language == "nb" or language == "nn"


def _is_norwegian(t: ParsedTag) -> Bool:
    return _is_norwegian_str(t.max_language.text)


def _is_pseudo_region(region: Optional[Region]) -> Bool:
    if region:
        var r = region.value().text.upper()
        return r == "XA" or r == "XB"
    return False


def _is_pseudo_tag(t: ParsedTag) -> Bool:
    return _is_pseudo_region(t.raw_region) or _is_pseudo_region(t.max_region)


def _script_eq(a: Optional[Script], b: Optional[Script]) -> Bool:
    if a:
        if b:
            return a.value().text == b.value().text
        return False
    if b:
        return False
    return True


def _region_eq(a: Optional[Region], b: Optional[Region]) -> Bool:
    if a:
        if b:
            return a.value().text == b.value().text
        return False
    if b:
        return False
    return True


def _variants_eq(a: List[String], b: List[String]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def _same_lang_script(t: ParsedTag, source: ParsedTag) -> Bool:
    return t.max_language.text == source.max_language.text and _script_eq(t.max_script, source.max_script)


def _same_max_region(t: ParsedTag, source: ParsedTag) -> Bool:
    return _region_eq(t.max_region, source.max_region)


def _same_raw_lang_region(t: ParsedTag, source: ParsedTag) -> Bool:
    return t.raw_language.text == source.raw_language.text and _region_eq(t.raw_region, source.raw_region)


def _same_variants(t: ParsedTag, source: ParsedTag) -> Bool:
    return _variants_eq(t.variants, source.variants)


def _pass_matches(pass_no: Int, t: ParsedTag, source: ParsedTag) -> Bool:
    if pass_no == 1:
        # maximized (language, script, region) + explicit language/region + matching variants.
        return (
            _same_lang_script(t, source)
            and _same_max_region(t, source)
            and _same_raw_lang_region(t, source)
            and _same_variants(t, source)
        )
    if pass_no == 2:
        return _same_lang_script(t, source) and _same_max_region(t, source) and _same_variants(t, source)
    if pass_no == 3:
        return _same_lang_script(t, source) and _same_max_region(t, source) and _same_raw_lang_region(t, source)
    if pass_no == 4:
        return _same_lang_script(t, source) and _same_max_region(t, source)
    if pass_no == 5:
        return _same_lang_script(t, source) and _same_variants(t, source)
    if pass_no == 6:
        return _same_lang_script(t, source)
    if pass_no == 7:
        return (
            _is_norwegian(source)
            and _is_norwegian(t)
            and _script_eq(t.max_script, source.max_script)
            and _same_variants(t, source)
        )
    return _is_norwegian(source) and _is_norwegian(t) and _script_eq(t.max_script, source.max_script)


def _find(pass_no: Int, targets: List[Optional[ParsedTag]], source: ParsedTag) -> Optional[Int]:
    for i in range(len(targets)):
        if targets[i]:
            if _pass_matches(pass_no, targets[i].value(), source):
                return i
    return None


def negotiate(preferred: List[String], supported: List[String]) -> Optional[Int]:
    """The best-matching supported locale for `preferred` (BCP 47 tags, most wanted first).

    Each preferred tag is maximized with CLDR likely subtags and matched in eight ranked passes against
    `supported` (see upstream `locale.rs` for the pass list), returning the first matching index in the
    highest-ranked pass. Returns the index into `supported`, or `None` when nothing matches."""
    var targets = List[Optional[ParsedTag]]()
    for tag in supported:
        var parsed = parse_maximized_tag(normalize_tag_sep(tag))
        if parsed:
            if _is_pseudo_tag(parsed.value()):
                targets.append(None)
            else:
                targets.append(parsed^)
        else:
            targets.append(None)
    for pref in preferred:
        var source = parse_maximized_tag(normalize_tag_sep(pref))
        if not source:
            continue
        var src = source.value().copy()
        for pass_no in range(1, 9):
            var found = _find(pass_no, targets, src)
            if found:
                return found
    return None
