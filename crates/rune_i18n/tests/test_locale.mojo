# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/tests/locale.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Upstream `negotiate` tests (all 11), ported as-is.

Port notes: `negotiate` takes and returns Mojo values, so `neg` wraps it: the preferred and supported
tags are `List[String]`, and `None` is returned as -1 (upstream `Some(n)` is `n`). The first upstream
test binds `let supported = [...]`; the binding is inlined.
"""

from std.testing import assert_equal, TestSuite
from rune_i18n.locale import negotiate


def neg(preferred: List[String], supported: List[String]) -> Int:
    var r = negotiate(preferred, supported)
    if r:
        return r.value()
    return -1


def test_preferred_tags_keep_their_language_and_script_with_extensions() raises:
    assert_equal(neg(["zh-TW-u-nu-hanidec", "en"], ["en", "zh-Hans", "zh-Hant"]), 2)


def test_supported_tags_can_specify_formatting_preferences() raises:
    assert_equal(neg(["de-AT"], ["en", "de-DE-u-co-phonebk"]), 1)


def test_negotiate_prefers_exact_region_before_same_language_and_script() raises:
    # Regression cases from #4378
    assert_equal(neg(["en-GB"], ["en-US", "en-GB"]), 1)
    assert_equal(neg(["en-US"], ["en-GB", "en-US"]), 1)
    assert_equal(neg(["en-GB"], ["en", "en-GB"]), 1)
    assert_equal(neg(["pt-BR"], ["pt-PT", "pt-BR"]), 1)
    assert_equal(neg(["pt-PT"], ["pt-BR", "pt-PT"]), 1)
    assert_equal(neg(["pt-PT"], ["pt", "pt-PT"]), 1)

    # Explicit vs bare default-region subtags
    assert_equal(neg(["en-US"], ["en", "en-US"]), 1)
    assert_equal(neg(["en"], ["en-US", "en"]), 1)
    assert_equal(neg(["pt-BR"], ["pt", "pt-BR"]), 1)
    assert_equal(neg(["pt-BR"], ["pt-PT", "pt"]), 1)
    assert_equal(neg(["en"], ["en-GB", "en-US"]), 1)

    # Unlisted region falls back to first matching (language, script)
    assert_equal(neg(["en-AU"], ["en-US", "en-GB"]), 0)
    assert_equal(neg(["es-419"], ["es-ES", "es-419"]), 1)
    assert_equal(neg(["es-AR"], ["es-ES", "es-MX"]), 0)

    # Underscores and mixed case normalize cleanly
    assert_equal(neg(["en_gb"], ["en-US", "en-GB"]), 1)
    assert_equal(neg(["PT-br"], ["pt-PT", "pt-BR"]), 1)


def test_negotiate_matches_chinese_and_multi_script_locales() raises:
    assert_equal(neg(["zh-Hans"], ["zh-Hant", "zh-Hans"]), 1)
    assert_equal(neg(["zh-Hant"], ["zh-Hans", "zh-Hant"]), 1)
    assert_equal(neg(["zh-TW"], ["zh-Hans", "zh-Hant"]), 1)
    assert_equal(neg(["zh-CN"], ["zh-Hant", "zh-Hans"]), 1)
    assert_equal(neg(["zh-HK"], ["zh-Hans", "zh-Hant"]), 1)
    assert_equal(neg(["zh-SG"], ["zh-Hant", "zh-Hans"]), 1)
    assert_equal(neg(["zh-HK"], ["zh-Hant", "zh-HK"]), 1)
    assert_equal(neg(["zh-TW"], ["zh-Hant-HK", "zh-Hant-TW"]), 1)
    assert_equal(neg(["zh-TW"], ["zh-Hant", "zh-TW"]), 1)
    assert_equal(neg(["zh-SG"], ["zh-CN", "zh-SG"]), 1)

    # Script mismatch must not match across scripts
    assert_equal(neg(["pa-PK"], ["pa-IN", "pa-Arab-PK"]), 1)
    assert_equal(neg(["pa-IN"], ["pa-Arab-PK"]), -1)
    assert_equal(neg(["sr-Latn"], ["sr", "sr-Latn"]), 1)
    assert_equal(neg(["sr-ME"], ["sr-RS", "sr-Latn"]), 1)


def test_negotiate_prefers_exact_norwegian_subtag_before_cross_tag_fallback() raises:
    # Regression cases from #4378
    assert_equal(neg(["nn"], ["nb", "nn"]), 1)
    assert_equal(neg(["nb"], ["nn", "nb"]), 1)
    assert_equal(neg(["no"], ["nb", "no"]), 1)
    assert_equal(neg(["no"], ["nn", "no"]), 1)
    assert_equal(neg(["nb"], ["no", "nb"]), 1)
    assert_equal(neg(["nn"], ["no", "nn"]), 1)

    # Explicit Norwegian regions and bare-vs-regional Norwegian subtags
    assert_equal(neg(["nn-NO"], ["nb-NO", "nn-NO"]), 1)
    assert_equal(neg(["nn-NO"], ["nn", "nn-NO"]), 1)
    assert_equal(neg(["nn-SE"], ["nb-SE", "nn-NO"]), 1)
    assert_equal(neg(["nb-NO"], ["no-NO", "nb-NO"]), 1)
    assert_equal(neg(["no-NO"], ["nb-NO", "no"]), 1)
    assert_equal(neg(["nb-NO"], ["no-NO", "nb"]), 1)
    assert_equal(neg(["nn-Latn"], ["nb-Latn", "nn"]), 1)

    # Cross-tag Norwegian fallback still works when exact subtag is absent
    assert_equal(neg(["nn"], ["en", "nb"]), 1)
    assert_equal(neg(["nb"], ["en", "nn"]), 1)
    assert_equal(neg(["nn"], ["en", "no"]), 1)
    assert_equal(neg(["nb"], ["en", "no"]), 1)
    assert_equal(neg(["no"], ["en", "nb"]), 1)
    assert_equal(neg(["no"], ["en", "nn"]), 1)
    # Script mismatch must not cross-match Norwegian
    assert_equal(neg(["nn-Cyrl"], ["nb-Latn"]), -1)


def test_negotiate_preserves_preferred_order_and_ignores_invalid_tags() raises:
    # First preferred tag falls back by (language, script) before trying second preferred tag
    assert_equal(neg(["en-GB", "fr"], ["en-US", "fr"]), 0)
    assert_equal(neg(["nn", "en"], ["en", "nb"]), 1)
    # Invalid tags are skipped without shifting supported indices
    assert_equal(neg(["", "not valid!", "en-GB"], ["bad tag", "en-US", "en-GB"]), 2)
    assert_equal(neg(["fr"], ["en", "de"]), -1)
    assert_equal(neg([], ["en"]), -1)
    assert_equal(neg(["en"], []), -1)


def test_negotiate_prefers_exact_variant_and_avoids_shadowing_base_locale() raises:
    # Regression cases from #6961: exact variant match is independent of catalog order
    assert_equal(neg(["ca-ES-valencia"], ["ca-ES", "ca-ES-valencia"]), 1)
    assert_equal(neg(["ca-ES-valencia"], ["ca-ES-valencia", "ca-ES"]), 0)

    # Base locale is not shadowed by an earlier variant catalog
    assert_equal(neg(["ca-ES"], ["ca-ES-valencia", "ca-ES"]), 1)
    assert_equal(neg(["ca"], ["ca-ES-valencia", "ca-ES"]), 1)

    # Likely-subtag variant matching works without an explicit region subtag
    assert_equal(neg(["ca-valencia"], ["ca-ES", "ca-ES-valencia"]), 1)
    assert_equal(neg(["ca-ES-valencia"], ["ca-ES", "ca-valencia"]), 1)


def test_negotiate_falls_back_from_missing_variant_and_ranks_region_vs_variant() raises:
    # Variant falls back to explicit region before bare language when absent
    assert_equal(neg(["ca-ES-valencia"], ["ca", "ca-ES"]), 1)
    assert_equal(neg(["ca-ES-valencia"], ["en", "ca"]), 1)

    # Same-region base beats cross-region variant, while cross-region variant beats cross-region base
    assert_equal(neg(["de-AT-1996"], ["de-AT", "de-CH-1996"]), 0)
    assert_equal(neg(["de-AT-1996"], ["de-CH-1996", "de-AT"]), 1)
    assert_equal(neg(["ca-AD-valencia"], ["ca-ES", "ca-ES-valencia"]), 1)

    # Norwegian cross-tag fallback prefers matching variant before variant-insensitive fallback
    assert_equal(neg(["nn-NO-fonipa"], ["nb-NO", "nb-NO-fonipa"]), 1)
    assert_equal(neg(["nn-NO-fonipa"], ["en", "nb-NO"]), 1)


def test_negotiate_normalizes_variant_case_order_extensions_and_keeps_preference_priority() raises:
    # Case, underscores, Unicode extensions, and canonical multi-variant ordering
    assert_equal(neg(["ca_es_VALENCIA"], ["ca-ES", "ca-ES-valencia"]), 1)
    assert_equal(neg(["ca-ES-valencia-u-nu-latn"], ["ca-ES", "ca-ES-valencia"]), 1)
    assert_equal(neg(["ca-ES-valencia"], ["ca-ES", "ca-ES-valencia-u-nu-latn"]), 1)
    assert_equal(neg(["sl-rozaj-biske-1994"], ["sl-SI", "sl-SI-1994-biske-rozaj"]), 1)
    assert_equal(neg(["sl-SI-rozaj-biske-1994"], ["sl-SI", "sl-SI-1994-biske-rozaj"]), 1)

    # Duplicate variant subtag is invalid and skipped in favor of later preferred tags
    assert_equal(neg(["ca-ES-valencia-valencia", "ca-ES"], ["ca-ES-valencia", "ca-ES"]), 1)

    # Earlier preferred language still wins via variant fallback before a later preferred language
    assert_equal(neg(["ca-ES-valencia", "es-ES"], ["es-ES", "ca-ES"]), 1)


def test_negotiate_preserves_script_tie_break_and_extension_parity() raises:
    # Explicit vs inferred default script keeps first-listed catalog tie-break
    assert_equal(neg(["en-US"], ["en-Latn-US", "en-US"]), 0)
    assert_equal(neg(["en-US"], ["en-US", "en-Latn-US"]), 0)

    # Extension subtags (-u-va-posix, -t-, -x-) are ignored and never treated as variants
    assert_equal(neg(["en-US-u-va-posix"], ["en-US", "en-US-posix"]), 0)
    assert_equal(neg(["en-US-u-va-posix"], ["en-US-posix", "en-US"]), 1)
    assert_equal(neg(["en-US-t-en-valencia"], ["en-US-valencia", "en-US"]), 1)
    assert_equal(neg(["en-US-x-valencia"], ["en-US-valencia", "en-US"]), 1)
    assert_equal(neg(["ca-ES-valencia-t-es-m0-iso"], ["ca-ES", "ca-ES-valencia"]), 1)
    assert_equal(neg(["ca-ES-valencia-x-private"], ["ca-ES", "ca-ES-valencia"]), 1)

    # Malformed RFC 5646 extensions (duplicate singleton, >8-char subtag) are rejected
    assert_equal(neg(["en-a-foo-a-bar", "fr"], ["en", "fr"]), 1)
    assert_equal(neg(["en-u-123456789", "fr"], ["en", "fr"]), 1)


def test_negotiate_never_selects_pseudo_locales_xa_or_xb() raises:
    assert_equal(neg(["en"], ["en-XA", "en"]), 1)
    assert_equal(neg(["en-XA"], ["en-XA", "en"]), 1)
    assert_equal(neg(["en-xa"], ["en-XA"]), -1)
    assert_equal(neg(["en-Latn-XA"], ["en-Latn-XA"]), -1)
    assert_equal(neg(["ar"], ["ar-XB", "ar"]), 1)
    assert_equal(neg(["ar-XB"], ["ar-XB", "ar"]), 1)
    assert_equal(neg(["ar-xb"], ["ar-XB"]), -1)
    assert_equal(neg(["en-US", "ar-EG"], ["en-XA", "ar-XB"]), -1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
