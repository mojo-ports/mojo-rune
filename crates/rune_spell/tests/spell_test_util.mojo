# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-spell/src/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared helpers for the ported rune-spell tests: byte literals, string lists, a temp directory."""

from std.ffi import external_call
from std.os import listdir, makedirs, remove, rmdir
from std.os.path import isdir, join
from std.pathlib import Path
from std.tempfile import mkdtemp
from std.testing import assert_equal, assert_false, assert_true

from rune_hunspell.hunspell_lib import Dictionary
from rune_spell.spell_hunspell import parse
from rune_spell.spell_util import ByteRange, slice_str


def bytes_of(s: String) -> List[UInt8]:
    var outs = List[UInt8]()
    var b = s.as_bytes()
    for i in range(len(b)):
        outs.append(b[i])
    return outs^


def raw(*vals: Int) -> List[UInt8]:
    """Arbitrary (possibly non-UTF-8) bytes."""
    var outs = List[UInt8]()
    for i in range(len(vals)):
        outs.append(UInt8(vals[i]))
    return outs^


def cat(a: List[UInt8], b: List[UInt8]) -> List[UInt8]:
    var outs = a.copy()
    for i in range(len(b)):
        outs.append(b[i])
    return outs^


def strs(*items: String) -> List[String]:
    var outs = List[String]()
    for i in range(len(items)):
        outs.append(items[i])
    return outs^


def words_at(text: String, ranges: List[ByteRange]) -> List[String]:
    var outs = List[String]()
    for i in range(len(ranges)):
        outs.append(slice_str(text, ranges[i].a, ranges[i].b))
    return outs^


def assert_strs(got: List[String], want: List[String]) raises:
    var ok = len(got) == len(want)
    if ok:
        for i in range(len(got)):
            if got[i] != want[i]:
                ok = False
                break
    if not ok:
        var g = String()
        for i in range(len(got)):
            g += "[" + got[i] + "]"
        var w = String()
        for i in range(len(want)):
            w += "[" + want[i] + "]"
        raise Error("lists differ: got ", g, " want ", w)


def assert_ranges(got: List[ByteRange], *want: Tuple[Int, Int]) raises:
    assert_equal(len(got), len(want))
    for i in range(len(want)):
        assert_equal(got[i].a, want[i][0])
        assert_equal(got[i].b, want[i][1])


def contains(list: List[String], s: String) -> Bool:
    for i in range(len(list)):
        if list[i] == s:
            return True
    return False


def rm_rf(path: String):
    try:
        var names = listdir(path)
        for i in range(len(names)):
            var p = join(path, names[i])
            if isdir(p):
                rm_rf(p)
            else:
                remove(p)
        rmdir(path)
    except:
        pass


struct TempDir(Movable):
    """A fresh temporary directory; call `cleanup()` at the end of the test (no drop at last use)."""

    var path: String

    def __init__(out self, label: String) raises:
        self.path = mkdtemp(prefix="rune-spell-test-" + label + "-")

    def write(self, name: String, bytes: List[UInt8]) raises:
        Path(join(self.path, name)).write_bytes(bytes)

    def join(self, name: String) -> String:
        return join(self.path, name)

    def cleanup(self):
        rm_rf(self.path)


def parse_ok(aff: List[UInt8], dic: List[UInt8]) raises -> Dictionary:
    """`parse(..).expect(..)`."""
    var o = parse(aff, dic)
    if not o:
        raise Error("parse failed")
    return o.take()


def chk(d: Dictionary, word: String) -> Bool:
    """`dict.check(word)`."""
    from rune_hunspell.hunspell_util import SV

    var r = d.check(SV.of(word))
    _ = word.byte_length()
    return r


def bad_words(aff: List[UInt8], dic: List[UInt8], text: String) raises -> List[String]:
    """The misspelled words of `text` against one dictionary (`hunspell::misspelled(&[&d], text)`)."""
    from rune_spell.spell_hunspell import misspelled

    var dicts = List[Dictionary]()
    dicts.append(parse_ok(aff, dic))
    var r = misspelled(dicts^, text)
    return words_at(text, r.found)


def _cstr(s: String) -> List[UInt8]:
    var b = bytes_of(s)
    b.append(0)
    return b^


def symlink(target: String, link: String):
    var t = _cstr(target)
    var l = _cstr(link)
    _ = external_call["symlink", Int32](t.unsafe_ptr(), l.unsafe_ptr())
    _ = t.unsafe_ptr()
    _ = l.unsafe_ptr()
    _ = len(t)
    _ = len(l)


from rune_spell.spell_hunspell import WordPredicate


struct ConstPred(Movable, WordPredicate):
    var val: Bool

    def __init__(out self, val: Bool):
        self.val = val

    def is_correct(mut self, word: String) -> Bool:
        return self.val


struct EqPred(Movable, WordPredicate):
    """Only `target` is correct."""

    var target: String

    def __init__(out self, target: String):
        self.target = target

    def is_correct(mut self, word: String) -> Bool:
        return word == self.target


struct DictPred(Movable, WordPredicate):
    """`|word| dict.check(word)`."""

    var d: Dictionary

    def __init__(out self, var d: Dictionary):
        self.d = d^

    def is_correct(mut self, word: String) -> Bool:
        return chk(self.d, word)


def assert_opt_int(got: Optional[Int], want: Int) raises:
    assert_true(Bool(got))
    assert_equal(got.value(), want)


def assert_no_int(got: Optional[Int]) raises:
    assert_false(Bool(got))
