# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/present_policy.rs (string helpers shared by present_policy, fallback and pick)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""ASCII string helpers: `eq_ignore_ascii_case`, word and substring search, env lookup."""


def _lower(b: UInt8) -> UInt8:
    if b >= 65 and b <= 90:
        return b + 32
    return b


def is_ascii(s: String) -> Bool:
    for b in s.as_bytes():
        if b >= 128:
            return False
    return True


def eq_ignore_ascii_case(a: String, b: String) -> Bool:
    var x = a.as_bytes()
    var y = b.as_bytes()
    if len(x) != len(y):
        return False
    for i in range(len(x)):
        if _lower(x[i]) != _lower(y[i]):
            return False
    return True


def contains_ascii_ignore_case(haystack: String, needle: String) -> Bool:
    var h = haystack.as_bytes()
    var n = needle.as_bytes()
    if len(n) == 0:
        return True
    if len(h) < len(n):
        return False
    for i in range(len(h) - len(n) + 1):
        var ok = True
        for j in range(len(n)):
            if _lower(h[i + j]) != _lower(n[j]):
                ok = False
                break
        if ok:
            return True
    return False


def _is_alnum(b: UInt8) -> Bool:
    return (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122)


def has_ascii_word_ignore_case(text: String, word: String) -> Bool:
    """`text.split(|c| !c.is_ascii_alphanumeric()).any(|t| t.eq_ignore_ascii_case(word))`."""
    var t = text.as_bytes()
    var w = word.as_bytes()
    var start = 0
    var n = len(t)
    var i = 0
    while i <= n:
        if i == n or not _is_alnum(t[i]):
            # token is t[start:i]
            if i - start == len(w):
                var ok = True
                for j in range(len(w)):
                    if _lower(t[start + j]) != _lower(w[j]):
                        ok = False
                        break
                if ok:
                    return True
            start = i + 1
        i += 1
    return False


def contains_ignore_case(haystack: String, needle: String) -> Bool:
    """pick.rs `contains_ignore_case`: ASCII fast path, else Unicode lowercase."""
    if len(needle.as_bytes()) == 0:
        return True
    if is_ascii(haystack) and is_ascii(needle):
        return contains_ascii_ignore_case(haystack, needle)
    return Bool(haystack.lower().find(needle.lower()))


def env_var(key: String) -> Optional[String]:
    """`rune_core::env::var`: `None` when unset or empty is not distinguished from unset here."""
    from std.os import getenv

    var v = getenv(key)
    if len(v.as_bytes()) == 0:
        return None
    return Optional[String](v)
