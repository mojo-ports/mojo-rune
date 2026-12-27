# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/full_faces/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Behavioural subset of `full_faces/tests.rs`. The upstream tests also assert the lazy content
hash accelerator (`faces[i].hash`), counts of `AsRef` byte reads (`TrackedBytes`) and run threads
with barriers; the Mojo `Registry` deduplicates by exact byte equality (no hashes, no `Arc`
pointers, one thread), so those assertions (and `concurrent_identical_registrations_insert_once_
with_same_blob_id`, `commit_staged_snapshot_retry...`'s concurrency) have no counterpart. What is
asserted here is their observable outcome: names, `newly registered`, counts, and blob identity."""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_text_fonts.fonts_blob import BlobIds
from rune_text_fonts.fonts_globals import FontGlobals, Registry, MODE_REPLACE

comptime ASSETS = "upstream/src/crates/rune-text-fonts/assets/"


def be16(mut out: List[UInt8], v: Int):
    out.append(UInt8((v >> 8) & 0xFF))
    out.append(UInt8(v & 0xFF))


def be32(mut out: List[UInt8], v: Int):
    out.append(UInt8((v >> 24) & 0xFF))
    out.append(UInt8((v >> 16) & 0xFF))
    out.append(UInt8((v >> 8) & 0xFF))
    out.append(UInt8(v & 0xFF))


def synthetic_sfnt(family: String, pad: Int) -> List[UInt8]:
    """A minimal valid SFNT (`OS/2`, `cmap`, `name`, plus a `pad ` table when `pad > 0`)."""
    var string_buf = List[UInt8]()
    for c in family.codepoints():
        be16(string_buf, Int(c))
    var name_table = List[UInt8]()
    be16(name_table, 0)
    be16(name_table, 1)
    be16(name_table, 18)
    be16(name_table, 3)
    be16(name_table, 1)
    be16(name_table, 0x0409)
    be16(name_table, 1)
    be16(name_table, len(string_buf))
    be16(name_table, 0)
    for b in string_buf:
        name_table.append(b)

    # Format 4 cmap mapping 'A' (0x41) -> gid 1.
    var delta = (1 - 0x41) & 0xFFFF
    var sub = List[UInt8]()
    var words: List[Int] = [4, 32, 0, 4, 2, 1, 0, 0x0041, 0xFFFF, 0, 0x0041, 0xFFFF]
    for w in words:
        be16(sub, w)
    be16(sub, delta)
    for w in [1, 0, 0]:
        be16(sub, w)
    var cmap = List[UInt8]()
    be16(cmap, 0)
    be16(cmap, 1)
    be16(cmap, 3)
    be16(cmap, 1)
    be32(cmap, 12)
    for b in sub:
        cmap.append(b)

    var os2 = List[UInt8]()
    for _ in range(78):
        os2.append(0)
    os2[4] = 400 >> 8
    os2[5] = 400 & 0xFF
    os2[7] = 5

    var tags = List[String]()
    var datas = List[List[UInt8]]()
    tags.append("OS/2")
    datas.append(os2^)
    tags.append("cmap")
    datas.append(cmap^)
    tags.append("name")
    datas.append(name_table^)
    if pad > 0:
        tags.append("pad ")
        var p = List[UInt8]()
        for _ in range(pad):
            p.append(0)
        datas.append(p^)
    # sort by tag (bytewise)
    for i in range(1, len(tags)):
        var j = i
        while j > 0 and tags[j] < tags[j - 1]:
            var tt = tags[j]
            tags[j] = tags[j - 1]
            tags[j - 1] = tt
            var td = datas[j].copy()
            datas[j] = datas[j - 1].copy()
            datas[j - 1] = td^
            j -= 1
    var sfnt = List[UInt8]()
    sfnt.append(0)
    sfnt.append(1)
    sfnt.append(0)
    sfnt.append(0)
    be16(sfnt, len(tags))
    for _ in range(6):
        sfnt.append(0)
    var offset = 12 + len(tags) * 16
    for i in range(len(tags)):
        for b in tags[i].as_bytes():
            sfnt.append(b)
        be32(sfnt, 0)
        be32(sfnt, offset)
        be32(sfnt, len(datas[i]))
        offset += (len(datas[i]) + 3) & ~3
    for i in range(len(tags)):
        for b in datas[i]:
            sfnt.append(b)
        while len(sfnt) % 4 != 0:
            sfnt.append(0)
    return sfnt^


def fams(*xs: String) -> List[String]:
    var l = List[String]()
    for x in xs:
        l.append(x)
    return l^


def check(r: Tuple[List[String], Bool], names: List[String], fresh: Bool) raises:
    assert_true(r[0] == names)
    assert_equal(r[1], fresh)


def test_unique_length_and_invalid_faces_skip_hashing() raises:
    var ids = BlobIds()
    var reg = Registry()
    var a = synthetic_sfnt("FamA", 0)
    var b = synthetic_sfnt("FamB", 16)
    assert_true(len(a) != len(b))
    check(reg.add_sfnt(a.copy(), MODE_REPLACE, ids), fams("FamA"), True)
    check(reg.add_sfnt(b.copy(), MODE_REPLACE, ids), fams("FamB"), True)
    assert_equal(len(reg.faces), 2)
    var zeros = List[UInt8]()
    for _ in range(len(a)):
        zeros.append(0)
    var junk = List[UInt8]()
    for c in "not-a-font".as_bytes():
        junk.append(c)
    var invalid = List[List[UInt8]]()
    invalid.append(List[UInt8]())
    invalid.append(junk^)
    invalid.append(zeros^)
    for inv in invalid:
        check(reg.add_sfnt(inv.copy(), MODE_REPLACE, ids), List[String](), False)
    assert_equal(len(reg.faces), 2)


def test_shared_copy_dedups_to_the_first_registration() raises:
    var ids = BlobIds()
    var reg = Registry()
    var a = synthetic_sfnt("FamA", 0)
    check(reg.add_sfnt(a.copy(), MODE_REPLACE, ids), fams("FamA"), True)
    check(reg.add_sfnt(a.copy(), MODE_REPLACE, ids), fams("FamA"), False)
    check(reg.add_sfnt(a.copy(), MODE_REPLACE, ids), fams("FamA"), False)
    assert_equal(len(reg.faces), 1)


def test_multiple_same_len_faces_register_distinct_and_dedup_by_exact_bytes() raises:
    var ids = BlobIds()
    var reg = Registry()
    var a = synthetic_sfnt("FamA", 0)
    var b = synthetic_sfnt("FamB", 0)
    var c = synthetic_sfnt("FamC", 0)
    var d = synthetic_sfnt("FamD", 0)
    assert_true(len(a) == len(b) and len(b) == len(c) and len(c) == len(d))
    check(reg.add_sfnt(a.copy(), MODE_REPLACE, ids), fams("FamA"), True)
    check(reg.add_sfnt(b.copy(), MODE_REPLACE, ids), fams("FamB"), True)
    check(reg.add_sfnt(c.copy(), MODE_REPLACE, ids), fams("FamC"), True)
    check(reg.add_sfnt(a.copy(), MODE_REPLACE, ids), fams("FamA"), False)
    check(reg.add_sfnt(b.copy(), MODE_REPLACE, ids), fams("FamB"), False)
    check(reg.add_sfnt(c.copy(), MODE_REPLACE, ids), fams("FamC"), False)
    assert_equal(len(reg.faces), 3)
    var zeros = List[UInt8]()
    for _ in range(len(a)):
        zeros.append(0)
    check(reg.add_sfnt(zeros^, MODE_REPLACE, ids), List[String](), False)
    check(reg.add_sfnt(d.copy(), MODE_REPLACE, ids), fams("FamD"), True)
    assert_equal(len(reg.faces), 4)


def test_arrive_preserves_blob_ids_and_dedups_inside_and_across_batches() raises:
    var a = synthetic_sfnt("FamA", 0)
    var b = synthetic_sfnt("FamB", 0)
    var c = synthetic_sfnt("FamC", 0)

    var g = FontGlobals(ASSETS)
    check(g.arrived.add_sfnt(a.copy(), MODE_REPLACE, g.ids), fams("FamA"), True)
    var a_id = g.arrived.faces[0].blob.id()
    var batch = List[List[UInt8]]()
    batch.append(b.copy())
    batch.append(List[UInt8]([UInt8(98), 97, 100]))
    assert_true(g.arrive(batch^) == fams("FamB"))
    assert_equal(g.full_faces_count(), 2)
    var bc = List[List[UInt8]]()
    bc.append(c.copy())
    check(g.add_font_checked(c.copy()), fams("FamC"), True)
    assert_equal(g.full_faces_count(), 3)
    assert_equal(g.arrived.faces[0].blob.id(), a_id)
    assert_true(g.arrived.faces[0].blob.id() != g.arrived.faces[1].blob.id())
    assert_true(g.arrived.faces[1].blob.id() != g.arrived.faces[2].blob.id())
    check(g.add_font_checked(a.copy()), fams("FamA"), False)
    assert_equal(g.full_faces_count(), 3)

    # Batch [B, A] where A is already registered keeps A's blob id and does not duplicate it.
    var g2 = FontGlobals(ASSETS)
    check(g2.arrived.add_sfnt(a.copy(), MODE_REPLACE, g2.ids), fams("FamA"), True)
    var a2 = g2.arrived.faces[0].blob.id()
    var dup_a = List[List[UInt8]]()
    dup_a.append(b.copy())
    dup_a.append(a.copy())
    assert_true(g2.arrive(dup_a^) == fams("FamB", "FamA"))
    assert_equal(g2.full_faces_count(), 2)
    assert_equal(g2.arrived.faces[0].blob.id(), a2)

    # Batch [B, B] deduplicates inside the batch against A + B.
    var g3 = FontGlobals(ASSETS)
    check(g3.arrived.add_sfnt(a.copy(), MODE_REPLACE, g3.ids), fams("FamA"), True)
    var a3 = g3.arrived.faces[0].blob.id()
    var dup_b = List[List[UInt8]]()
    dup_b.append(b.copy())
    dup_b.append(b.copy())
    assert_true(g3.arrive(dup_b^) == fams("FamB"))
    assert_equal(g3.full_faces_count(), 2)
    assert_equal(g3.arrived.faces[0].blob.id(), a3)
    assert_true(g3.arrived.faces[1].blob.id() != a3)

    # A staged batch holding a duplicate of an already registered A plus B registers only B.
    var g4 = FontGlobals(ASSETS)
    check(g4.arrived.add_sfnt(a.copy(), MODE_REPLACE, g4.ids), fams("FamA"), True)
    var a4 = g4.arrived.faces[0].blob.id()
    var mixed = List[List[UInt8]]()
    mixed.append(a.copy())
    mixed.append(b.copy())
    assert_true(g4.arrive(mixed^) == fams("FamA", "FamB"))
    assert_equal(len(g4.arrived.faces), 2)
    assert_equal(g4.arrived.faces[0].blob.id(), a4)
    assert_true(g4.arrived.faces[1].families == fams("FamB"))

    # Overlapping `arrive` batches in either order insert each face once.
    var g5 = FontGlobals(ASSETS)
    var ab = List[List[UInt8]]()
    ab.append(a.copy())
    ab.append(b.copy())
    var ba = List[List[UInt8]]()
    ba.append(b.copy())
    ba.append(a.copy())
    assert_equal(len(g5.arrive(ab^)), 2)
    assert_equal(len(g5.arrive(ba^)), 2)
    assert_equal(len(g5.arrived.faces), 2)
    assert_true(g5.arrived.faces[0].blob.id() != g5.arrived.faces[1].blob.id())


def test_decode_owned_face_keeps_the_sfnt_bytes() raises:
    var a = synthetic_sfnt("FamA", 0)
    var g = FontGlobals(ASSETS)
    var r = g.arrive_one(a.copy())
    assert_true(r[0] == fams("FamA"))
    assert_true(r[1])
    assert_true(g.arrived.faces[0].blob.data == a)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
