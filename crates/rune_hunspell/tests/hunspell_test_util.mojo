# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-hunspell/tests/hunspell.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared helpers for the ported rune-hunspell tests (Rust `Result`/`Vec` idioms)."""

from rune_hunspell.hunspell_error import HunspellError, HunspellErrorKind
from rune_hunspell.hunspell_lib import Dictionary
from rune_hunspell.hunspell_util import SV


def dnew(aff: String, dic: String) raises -> Dictionary:
    """`Dictionary::new(..).expect(..)`."""
    try:
        return Dictionary.new(SV.of(aff), SV.of(dic))
    except e:
        raise Error("Dictionary.new failed: ", e)


def new_err(aff: String, dic: String) -> HunspellError:
    """`Dictionary::new(..)` result as an error; kind `HunspellErrorKind.Ok_` surrogate: line -2 means success."""
    try:
        var d = Dictionary.new(SV.of(aff), SV.of(dic))
        _ = d^
        return HunspellError(HunspellErrorKind.EmptyWord, -2)
    except e:
        return e


def new_ok(aff: String, dic: String) -> Bool:
    return new_err(aff, dic).line == -2


def add_err(mut d: Dictionary, word: String) -> HunspellError:
    try:
        d.add(SV.of(word))
        return HunspellError(HunspellErrorKind.EmptyWord, -2)
    except e:
        return e


def err_is(e: HunspellError, kind: HunspellErrorKind, line: Int) -> Bool:
    """`matches!(r, Err(HunspellError::kind { line }))`; `line < 0` matches any line."""
    if e.line == -2:
        return False
    return e.kind == kind and (line < 0 or e.line == line)


def dadd(mut d: Dictionary, word: String) raises:
    try:
        d.add(SV.of(word))
    except e:
        raise Error("add failed: ", e)


def chk(d: Dictionary, word: String) -> Bool:
    return d.check(SV.of(word))


def sug(d: Dictionary, word: String, mut outs: List[String]):
    d.suggest(SV.of(word), outs)


def suggest(d: Dictionary, word: String) -> List[String]:
    var outs = List[String]()
    d.suggest(SV.of(word), outs)
    return outs^


def has(outs: List[String], s: String) -> Bool:
    for i in range(len(outs)):
        if outs[i] == s:
            return True
    return False


def first_is(outs: List[String], s: String) -> Bool:
    return len(outs) > 0 and outs[0] == s


def eq_list(outs: List[String], expected: List[String]) -> Bool:
    if len(outs) != len(expected):
        return False
    for i in range(len(outs)):
        if outs[i] != expected[i]:
            return False
    return True


def rep(s: String, n: Int) -> String:
    var r = String()
    for _ in range(n):
        r += s
    return r^


def s(x: String) -> String:
    return x


def s(x: Int) -> String:
    return String(x)
