# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/lazy_pua.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests of `lazy_pua.rs`. Not ported: `load_installed_skips_deferred_lazy_pua_family_without_poisoning_or_skipping_others`
and `load_installed_falls_back_when_deferred_lazy_pua_fails_to_materialize` (they drive
`FontState::load_installed`, the OS font catalog lookup of step 40, and return early without it).
Run from the repository root."""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_text_fonts.fonts_aliases import peek_family_names
from rune_text_fonts.fonts_lazy_pua import (
    GlobalLazyPua,
    LP_IDLE,
    LazyPuaState,
    StaticFont,
    step_materialized,
    step_pua_observed,
    step_register,
)
from rune_text_fonts.golden.golden_collection import read_file

comptime ASSETS = "upstream/src/crates/rune-text-fonts/assets/"


@fieldwise_init
struct NameEntry(Copyable):
    var platform: Int
    var encoding: Int
    var lang: Int
    var name_id: Int
    var value: String


def be16(mut out: List[UInt8], v: Int):
    out.append(UInt8((v >> 8) & 0xFF))
    out.append(UInt8(v & 0xFF))


def be32(mut out: List[UInt8], v: Int):
    out.append(UInt8((v >> 24) & 0xFF))
    out.append(UInt8((v >> 16) & 0xFF))
    out.append(UInt8((v >> 8) & 0xFF))
    out.append(UInt8(v & 0xFF))


def push_str(mut out: List[UInt8], s: String):
    for b in s.as_bytes():
        out.append(b)


def build_name_table(entries: List[NameEntry]) -> List[UInt8]:
    var strings = List[UInt8]()
    var records = List[List[Int]]()
    for e in entries:
        var offset = len(strings)
        for c in e.value.codepoints():
            var v = Int(c)
            if v >= 0x10000:
                v -= 0x10000
                be16(strings, 0xD800 + (v >> 10))
                be16(strings, 0xDC00 + (v & 0x3FF))
            else:
                be16(strings, v)
        records.append([e.platform, e.encoding, e.lang, e.name_id, len(strings) - offset, offset])
    var storage_off = 6 + len(records) * 12
    var table = List[UInt8]()
    be16(table, 0)
    be16(table, len(records))
    be16(table, storage_off)
    for r in records:
        for k in range(6):
            be16(table, r[k])
    for b in strings:
        table.append(b)
    return table^


def push_single_table_sfnt_header(mut out: List[UInt8], name_offset: Int, name_len: Int):
    out.append(0)
    out.append(1)
    out.append(0)
    out.append(0)
    be16(out, 1)
    be16(out, 16)
    be16(out, 0)
    be16(out, 0)
    push_str(out, "name")
    be32(out, 0)
    be32(out, name_offset)
    be32(out, name_len)


def pad4(mut out: List[UInt8]):
    while len(out) % 4 != 0:
        out.append(0)


def build_name_only_sfnt(entries: List[NameEntry]) -> List[UInt8]:
    var name = build_name_table(entries)
    var out = List[UInt8]()
    push_single_table_sfnt_header(out, 28, len(name))
    for b in name:
        out.append(b)
    pad4(out)
    return out^


def build_name_only_ttc(faces: List[List[NameEntry]]) -> List[UInt8]:
    var tables = List[List[UInt8]]()
    for f in faces:
        tables.append(build_name_table(f))
    var headers_start = 12 + len(faces) * 4
    var data_start = headers_start + len(faces) * 28
    var out = List[UInt8]()
    push_str(out, "ttcf")
    be32(out, 0x00010000)
    be32(out, len(faces))
    for i in range(len(faces)):
        be32(out, headers_start + i * 28)
    var off = data_start
    for t in tables:
        push_single_table_sfnt_header(out, off, len(t))
        off += (len(t) + 3) & ~3
    for t in tables:
        for b in t:
            out.append(b)
        pad4(out)
    return out^


def ne(platform: Int, enc: Int, lang: Int, id: Int, v: String) -> NameEntry:
    return NameEntry(platform, enc, lang, id, v)


def entries(*xs: NameEntry) -> List[NameEntry]:
    var l = List[NameEntry]()
    for x in xs:
        l.append(x.copy())
    return l^


def strs(*xs: String) -> List[String]:
    var l = List[String]()
    for x in xs:
        l.append(x)
    return l^


def sf(id: Int, data: List[UInt8]) -> List[StaticFont]:
    var l = List[StaticFont]()
    l.append(StaticFont(id, data.copy()))
    return l^


def test_peek_family_names_reads_name_table_for_sfnt_ttc_and_ignores_non_sfnt() raises:
    var plex = read_file(ASSETS + "IBMPlexMono-Regular.ttf")
    var inter_semibold = read_file(ASSETS + "Inter-SemiBold.ttf")
    assert_true(peek_family_names(plex) == strs("ibm plex mono"))
    assert_true(peek_family_names(inter_semibold) == strs("inter"))

    var legacy = build_name_only_sfnt(entries(ne(3, 1, 0x0409, 1, "Legacy Icons")))
    assert_true(peek_family_names(legacy) == strs("legacy icons"))

    var zh = chr(0x5F00) + chr(0x6E90) + chr(0x7B49) + chr(0x5BBD) + chr(0x56FE) + chr(0x6807)
    var localized = build_name_only_sfnt(
        entries(
            ne(3, 1, 0x0409, 16, "OpenMono Icons"),
            ne(3, 1, 0x0409, 21, "OpenMono Icons WWS"),
            ne(3, 1, 0x0409, 1, "OpenMono Icons"),
            ne(3, 1, 0x0804, 1, zh),
        )
    )
    assert_true(peek_family_names(localized) == strs("openmono icons", "openmono icons wws", zh))

    var suffixed = build_name_only_sfnt(entries(ne(3, 1, 0x0409, 16, "Mono Icons"), ne(3, 1, 0x0409, 1, "Mono Icons Bold")))
    assert_true(peek_family_names(suffixed) == strs("mono icons"))

    var faces = List[List[NameEntry]]()
    faces.append(entries(ne(3, 1, 0x0409, 16, "Pack One"), ne(3, 1, 0x0409, 1, "Pack One")))
    faces.append(entries(ne(3, 1, 0x0409, 1, "Pack Two")))
    var ttc = build_name_only_ttc(faces)
    assert_true(peek_family_names(ttc) == strs("pack one", "pack two"))

    assert_equal(len(peek_family_names(List[UInt8]())), 0)
    assert_equal(len(peek_family_names([UInt8(0), 1, 0, 0])), 0)
    var woff2: List[UInt8] = [UInt8(0x77), 0x4F, 0x46, 0x32, 0, 1, 0, 0, 0, 0, 0, 0x20]
    assert_equal(len(peek_family_names(woff2)), 0)


def test_pending_family_peek_is_lazy_incremental_and_cleared_on_materialize() raises:
    var plex = read_file(ASSETS + "IBMPlexMono-Regular.ttf")
    var minimal = build_name_only_sfnt(entries(ne(3, 1, 0x0409, 16, "Header Only Icons")))
    var state = LazyPuaState()
    assert_false(state.matches_pending_family("header only icons"))

    _ = step_register(state, sf(1, minimal))
    assert_true(state.is_pending())
    assert_equal(state.pending_len(), 1)
    assert_equal(state.peeked_len, 0)  # register must not touch pending font bytes

    assert_true(state.matches_pending_family("header only icons"))
    assert_false(state.matches_pending_family("unrelated family"))
    assert_true(state.is_pending())  # peeking must not materialize pending slices
    assert_equal(state.peeked_len, 1)

    var both = sf(1, minimal)
    both.append(StaticFont(2, plex.copy()))
    _ = step_register(state, both)
    assert_equal(state.pending_len(), 2)
    assert_equal(state.peeked_len, 1)
    assert_true(state.matches_pending_family("ibm plex mono"))
    assert_true(state.matches_pending_family("header only icons"))
    assert_equal(state.peeked_len, 2)

    var eff = step_pua_observed(state)
    assert_equal(eff.kind, 2)  # Materialize
    assert_equal(state.peeked_len, 0)
    assert_false(state.matches_pending_family("header only icons"))

    _ = step_materialized(state, strs("IBM Plex Mono"))
    assert_equal(state.peeked_len, 0)
    assert_false(state.matches_pending_family("ibm plex mono"))


def test_global_materialized_aliases_match_wws_and_localized_names_without_extra_alloc() raises:
    var plex = read_file(ASSETS + "IBMPlexMono-Regular.ttf")
    var g = GlobalLazyPua()
    _ = step_register(g.state, sf(1, plex))
    _ = step_pua_observed(g.state)
    g.record_materialized_aliases(plex, strs("IBM Plex Mono"))
    _ = step_materialized(g.state, strs("IBM Plex Mono"))
    assert_equal(len(g.materialized_aliases), 0)
    assert_true(g.matches_materialized_family("ibm plex mono"))
    assert_false(g.matches_materialized_family("unrelated family"))

    var zh = chr(0x5F00) + chr(0x6E90) + chr(0x7B49) + chr(0x5BBD) + chr(0x56FE) + chr(0x6807)
    var aliased = build_name_only_sfnt(
        entries(
            ne(3, 1, 0x0409, 16, "OpenMono Icons"),
            ne(3, 1, 0x0409, 21, "OpenMono Icons WWS"),
            ne(3, 1, 0x0409, 1, "OpenMono Icons"),
            ne(3, 1, 0x0804, 1, zh),
        )
    )
    _ = step_register(g.state, sf(2, aliased))
    assert_equal(g.state.peeked_len, 0)
    _ = step_pua_observed(g.state)
    g.record_materialized_aliases(aliased, strs("OpenMono Icons"))
    _ = step_materialized(g.state, strs("OpenMono Icons"))
    assert_true(g.materialized_aliases == strs("openmono icons wws", zh))
    assert_true(g.matches_materialized_family("openmono icons"))
    assert_true(g.matches_materialized_family("openmono icons wws"))
    assert_true(g.matches_materialized_family(zh))
    assert_false(g.matches_materialized_family("runebrokenlazypuaicons"))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
