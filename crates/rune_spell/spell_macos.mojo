# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-spell/src/macos.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""AppKit's shared `NSSpellChecker`, which picks each text's language itself as Chromium's does on macOS.

Reached through `std.ffi.external_call` on the Objective-C runtime (`objc_msgSend`, `objc_getClass`,
`sel_registerName`) with AppKit loaded by `dlopen`; no C shim. Every message goes through one
declaration, `_send`, because a symbol may be declared with only one signature per program: its
return type is the two-word `NSRange` (an object or `BOOL` result is its first word) and every
argument is an `Int` (an `NSRange` argument is two of them). Each public call runs inside an
autorelease pool, standing in for the run loop's.

Ported: the synchronous check (`misspelled`), `suggest`, `learn`, the substitution preferences,
`user_replacements`, `user_quotes` and the pure helpers of the asynchronous path (UTF-16 to byte
maps, `preserved_prefix_ranges`). Not ported (left for the Objective-C step, ROADMAP step 101):
`request_misspelled` and `drain_async`, which need an Objective-C block (`RcBlock`) as
`requestCheckingOfString:...completionHandler:`'s argument, a `Wake` handle and the reply-queue
hand-off; this port always takes upstream's synchronous (`wake == None`) path.
"""

from std.ffi import external_call
from std.sys import CompilationTarget

from rune_spell.spell_substitutions import (
    DefaultItem,
    Quotes,
    Replacement,
    SystemSubstitutionPrefs,
    merge_replacement_pairs,
)
from rune_spell.spell_util import ByteRange

comptime IS_MACOS = CompilationTarget.is_macos()
comptime NOT_FOUND = 0x7FFFFFFFFFFFFFFF
"""`NSNotFound`, the location of a range that found nothing."""
comptime OFF_THREAD = False
"""AppKit's `NSSpellChecker` must be initialized on the main thread."""


@fieldwise_init
struct NSRange(RegisterPassable, Copyable, ImplicitlyCopyable):
    var location: Int
    var length: Int


def _send(recv: Int, s: Int, a: Int = 0, b: Int = 0, c: Int = 0, d: Int = 0, e: Int = 0) -> NSRange:
    comptime if IS_MACOS:
        return external_call["objc_msgSend", NSRange](recv, s, a, b, c, d, e)
    else:
        return NSRange(0, 0)


def _cstr(s: String) -> List[UInt8]:
    """`s` plus a NUL terminator (a Mojo `String`'s buffer is not guaranteed to have one)."""
    var b = List[UInt8](capacity=s.byte_length() + 1)
    var src = s.as_bytes()
    for i in range(len(src)):
        b.append(src[i])
    b.append(0)
    return b^


def _sel(name: String) -> Int:
    comptime if IS_MACOS:
        var c = _cstr(name)
        var r = external_call["sel_registerName", Int](c.unsafe_ptr())
        _ = len(c)
        return r
    else:
        return 0


def _cls(name: String) -> Int:
    comptime if IS_MACOS:
        var c = _cstr(name)
        var r = external_call["objc_getClass", Int](c.unsafe_ptr())
        _ = len(c)
        return r
    else:
        return 0


def _msg(recv: Int, sel: String, a: Int = 0, b: Int = 0, c: Int = 0, d: Int = 0, e: Int = 0) -> Int:
    """An object / integer result."""
    return _send(recv, _sel(sel), a, b, c, d, e).location


def _msg_bool(recv: Int, sel: String, a: Int = 0) -> Bool:
    return (_send(recv, _sel(sel), a).location & 0xFF) != 0


def _pool_push() -> Int:
    comptime if IS_MACOS:
        return external_call["objc_autoreleasePoolPush", Int]()
    else:
        return 0


def _pool_pop(p: Int):
    comptime if IS_MACOS:
        _ = external_call["objc_autoreleasePoolPop", Int](p)



def _load_appkit():
    comptime if IS_MACOS:
        var path = _cstr("/System/Library/Frameworks/AppKit.framework/AppKit")
        _ = external_call["dlopen", Int](path.unsafe_ptr(), Int32(2))
        _ = len(path)


def _ns_string(s: String) -> Int:
    """`[NSString stringWithUTF8String:]` (`s` must stay alive until the call returns)."""
    var c = _cstr(s)
    var r = _msg(_cls("NSString"), "stringWithUTF8String:", Int(c.unsafe_ptr()))
    _ = len(c)
    return r


def _as_string(obj: Int) -> Optional[String]:
    """The object as a Mojo `String` if it is an `NSString`."""
    if obj == 0:
        return None
    if not _msg_bool(obj, "isKindOfClass:", _cls("NSString")):
        return None
    var p = _msg(obj, "UTF8String")
    if p == 0:
        return None
    var bytes = List[UInt8]()
    var q = Pointer[UInt8, MutUntrackedOrigin](unsafe_from_address=p)
    var i = 0
    while True:
        var c = q.unsafe_load(i)
        if c == 0:
            break
        bytes.append(c)
        i += 1
    return String(unsafe_from_utf8=Span(bytes))


def shared_spell_checker() -> Int:
    """The shared `NSSpellChecker`, or `0` off the main thread (AppKit's contract) or off macOS."""
    comptime if IS_MACOS:
        _load_appkit()
        if not _msg_bool(_cls("NSThread"), "isMainThread"):
            return 0
        return _msg(_cls("NSSpellChecker"), "sharedSpellChecker")
    else:
        return 0


def utf16_to_byte_map(text: String) -> List[Int]:
    """Byte offset of each UTF-16 unit of `text`, plus `text.len()` at the end."""
    var bytes = List[Int](capacity=text.byte_length() + 1)
    var b = text.as_bytes()
    var i = 0
    var n = len(b)
    while i < n:
        var c = b[i]
        var l = 1
        var u16 = 1
        if c >= 0xF0:
            l = 4
            u16 = 2
        elif c >= 0xE0:
            l = 3
        elif c >= 0xC0:
            l = 2
        for _ in range(u16):
            bytes.append(i)
        i += l
    bytes.append(n)
    return bytes^


def common_prefix_len(a: String, b: String) -> Int:
    """Length in bytes of the longest common prefix of `a` and `b` made of whole characters."""
    var x = a.as_bytes()
    var y = b.as_bytes()
    var n = 0
    var i = 0
    while i < len(x) and i < len(y):
        var c = x[i]
        var l = 1
        if c >= 0xF0:
            l = 4
        elif c >= 0xE0:
            l = 3
        elif c >= 0xC0:
            l = 2
        if i + l > len(x) or i + l > len(y):
            break
        var same = True
        for k in range(l):
            if x[i + k] != y[i + k]:
                same = False
                break
        if not same:
            break
        n += l
        i += l
    return n


def preserved_prefix_ranges(last_text: String, last_ranges: List[ByteRange], text: String) -> List[ByteRange]:
    """The previous text's misspelled ranges that lie wholly inside the prefix it shares with `text`
    and end at a non-alphanumeric byte, so existing marks before the caret do not flicker."""
    var outs = List[ByteRange]()
    if len(last_ranges) == 0 or last_text.byte_length() == 0:
        return outs^
    var prefix = common_prefix_len(last_text, text)
    if prefix == 0:
        return outs^
    var bytes = text.as_bytes()
    for i in range(len(last_ranges)):
        var a = last_ranges[i].a
        var b = last_ranges[i].b
        if b <= prefix and a < b:
            var ok = True
            if b < len(bytes):
                var ch = bytes[b]
                var alnum = (ch >= 48 and ch <= 57) or (ch >= 65 and ch <= 90) or (ch >= 97 and ch <= 122)
                ok = not alnum
            if ok:
                outs.append(ByteRange(a, b))
    return outs^


def _is_ascii(s: String) -> Bool:
    var b = s.as_bytes()
    for i in range(len(b)):
        if b[i] >= 0x80:
            return False
    return True


def misspelled(text: String) -> List[ByteRange]:
    """Synchronous check: each misspelled range via `checkSpellingOfString:startingAt:`."""
    var found = List[ByteRange]()
    var pool = _pool_push()
    var checker = shared_spell_checker()
    if checker == 0:
        _pool_pop(pool)
        return found^
    var ascii = _is_ascii(text)
    var map = List[Int]()
    var utf16_len = text.byte_length()
    if not ascii:
        map = utf16_to_byte_map(text)
        utf16_len = len(map) - 1
    var ns = _ns_string(text)
    var from_ = 0
    while from_ < utf16_len:
        var r = _send(checker, _sel("checkSpellingOfString:startingAt:"), ns, from_)
        if r.location == NOT_FOUND or r.length == 0 or r.location < from_:
            break
        var u0 = r.location
        var u1 = r.location + r.length
        if ascii:
            if u0 < u1 and u1 <= text.byte_length():
                found.append(ByteRange(u0, u1))
        elif u0 < len(map) and u1 < len(map):
            found.append(ByteRange(map[u0], map[u1]))
        from_ = u1
    _pool_pop(pool)
    return found^


def suggest(word: String) -> List[String]:
    """`guessesForWordRange:inString:language:inSpellDocumentWithTag:`."""
    var outs = List[String]()
    var pool = _pool_push()
    var checker = shared_spell_checker()
    if checker == 0:
        _pool_pop(pool)
        return outs^
    var ns = _ns_string(word)
    var len16 = _msg(ns, "length")
    var guesses = _msg(checker, "guessesForWordRange:inString:language:inSpellDocumentWithTag:", 0, len16, ns, 0, 0)
    if guesses != 0:
        var n = _msg(guesses, "count")
        for i in range(n):
            var s = _as_string(_msg(guesses, "objectAtIndex:", i))
            if s:
                outs.append(s.take())
    _pool_pop(pool)
    return outs^


def available() -> List[String]:
    """None to choose: AppKit finds each text's language itself."""
    return List[String]()


def preferred() -> List[String]:
    return List[String]()


def english_name(tag: String) -> String:
    return tag


def learn(word: String):
    var pool = _pool_push()
    var checker = shared_spell_checker()
    if checker != 0:
        _ = _msg(checker, "learnWord:", _ns_string(word))
    _pool_pop(pool)


def _class_flag(sel: String) -> Bool:
    comptime if IS_MACOS:
        _load_appkit()
        var c = _cls("NSSpellChecker")
        if c == 0 or not _msg_bool(c, "respondsToSelector:", _sel(sel)):
            return False
        return _msg_bool(c, sel)
    else:
        return False


def system_substitution_prefs() -> SystemSubstitutionPrefs:
    var pool = _pool_push()
    var p = SystemSubstitutionPrefs(
        _class_flag("isAutomaticQuoteSubstitutionEnabled"),
        _class_flag("isAutomaticDashSubstitutionEnabled"),
        _class_flag("isAutomaticTextReplacementEnabled"),
        _class_flag("isAutomaticPeriodSubstitutionEnabled"),
    )
    _pool_pop(pool)
    return p


def user_replacements() -> List[Replacement]:
    """`NSUserDefaults`'s `NSUserDictionaryReplacementItems` merged with
    `NSSpellChecker.userReplacementsDictionary`."""
    var defaults_items = List[DefaultItem]()
    var checker_items = List[Replacement]()
    var pool = _pool_push()
    var defaults = _msg(_cls("NSUserDefaults"), "standardUserDefaults")
    if defaults != 0:
        var arr = _msg(defaults, "arrayForKey:", _ns_string("NSUserDictionaryReplacementItems"))
        if arr != 0:
            var k_replace = _ns_string("replace")
            var k_with = _ns_string("with")
            var k_on = _ns_string("on")
            var n = _msg(arr, "count")
            for i in range(n):
                var entry = _msg(arr, "objectAtIndex:", i)
                if entry == 0 or not _msg_bool(entry, "isKindOfClass:", _cls("NSDictionary")):
                    continue
                var enabled = True
                var val = _msg(entry, "objectForKey:", k_on)
                if val != 0:
                    if _msg_bool(val, "isKindOfClass:", _cls("NSNumber")):
                        enabled = _msg_bool(val, "boolValue")
                    else:
                        var s = _as_string(val)
                        if s:
                            var t = s.value()
                            enabled = not (t == "0" or t == "NO" or t == "no" or t == "false" or t == "FALSE")
                var r = _as_string(_msg(entry, "objectForKey:", k_replace))
                var w = _as_string(_msg(entry, "objectForKey:", k_with))
                if r and w:
                    defaults_items.append(DefaultItem(r.take(), w.take(), enabled))
    var checker = shared_spell_checker()
    if checker != 0:
        var dict = _msg(checker, "userReplacementsDictionary")
        if dict != 0:
            var keys = _msg(dict, "allKeys")
            var n = _msg(keys, "count")
            for i in range(n):
                var key = _msg(keys, "objectAtIndex:", i)
                var ks = _as_string(key)
                if not ks:
                    continue
                var vs = _as_string(_msg(dict, "objectForKey:", key))
                if vs:
                    checker_items.append(Replacement(ks.take(), vs.take()))
    _pool_pop(pool)
    return merge_replacement_pairs(defaults_items, checker_items)


def user_quotes(language: String) -> Optional[Quotes]:
    """`userQuotesArrayForLanguage:` as `[double_open, double_close, single_open, single_close]`."""
    var pool = _pool_push()
    var checker = shared_spell_checker()
    if checker == 0:
        _pool_pop(pool)
        return None
    var arr = _msg(checker, "userQuotesArrayForLanguage:", _ns_string(language))
    var result: Optional[Quotes] = None
    if arr != 0 and _msg(arr, "count") >= 4:
        var a = _as_string(_msg(arr, "objectAtIndex:", 0))
        var b = _as_string(_msg(arr, "objectAtIndex:", 1))
        var c = _as_string(_msg(arr, "objectAtIndex:", 2))
        var d = _as_string(_msg(arr, "objectAtIndex:", 3))
        if a and b and c and d:
            result = Quotes(a.take(), b.take(), c.take(), d.take())
    _pool_pop(pool)
    return result^
