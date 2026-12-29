# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/guard/lex.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Zero-dependency Rust lexer, balanced delimiter tree, and canonical token renderer for `guard`.

Deviations from Rust:
- `Token` is one struct with a `kind` tag (`TOK_*`) instead of an enum. `Group` keeps its children in
  `children`; `LitKind::Int(s)` / `Float(s)` keep the suffix in `suffix`.
- Characters are Unicode code points (`Int`). Byte offsets match Rust's; `char` predicates use
  `is_alphabetic_cp` from rune_spell (the Unicode Alphabetic table). `is_alphanumeric` is approximated
  as Alphabetic or ASCII digit (Unicode Nd outside ASCII is not in the table).
- Failures raise `Error` with the same message Rust's `GuardError` carries (`GuardError` is a value
  struct, see guard/mod.mojo; the caller wraps the message).
- `Vec<Token>` results are `List[Token]`; `HashSet<String>` is `Set[String]`.
"""

from std.collections import Set

from rune_spell.spell_util import is_alphabetic_cp

comptime DELIM_PAREN = 0
comptime DELIM_BRACKET = 1
comptime DELIM_BRACE = 2

comptime TOK_IDENT = 0
comptime TOK_LIFETIME = 1
comptime TOK_LIT = 2
comptime TOK_PUNCT = 3
comptime TOK_GROUP = 4

comptime LIT_INT = 0
comptime LIT_FLOAT = 1
comptime LIT_STR = 2
comptime LIT_BYTESTR = 3
comptime LIT_CSTR = 4
comptime LIT_BYTE = 5
comptime LIT_CHAR = 6
comptime LIT_BOOL = 7


struct Token(Copyable, Defaultable, Movable):
    """Rust `Token`. Fields used per `kind`:
    - TOK_IDENT: `text` (raw form, may start with `r#`).
    - TOK_LIFETIME: `text` (name without the quote).
    - TOK_LIT: `lit` (LIT_*), `text` (raw source), `suffix` (LIT_INT / LIT_FLOAT only).
    - TOK_PUNCT: `ch` (code point), `joint`.
    - TOK_GROUP: `delim` (DELIM_*), `children`.
    """

    var kind: Int
    var text: String
    var lit: Int
    var suffix: String
    var ch: Int
    var joint: Bool
    var delim: Int
    var children: List[Token]

    def __init__(out self):
        self.kind = TOK_IDENT
        self.text = String()
        self.lit = LIT_BOOL
        self.suffix = String()
        self.ch = 0
        self.joint = False
        self.delim = DELIM_PAREN
        self.children = List[Token]()

    @staticmethod
    def ident(var name: String) -> Token:
        var t = Token()
        t.kind = TOK_IDENT
        t.text = name^
        return t^

    @staticmethod
    def lifetime(var name: String) -> Token:
        var t = Token()
        t.kind = TOK_LIFETIME
        t.text = name^
        return t^

    @staticmethod
    def lit_of(kind: Int, var raw: String, var suffix: String = String()) -> Token:
        var t = Token()
        t.kind = TOK_LIT
        t.lit = kind
        t.text = raw^
        t.suffix = suffix^
        return t^

    @staticmethod
    def punct(ch: Int, joint: Bool) -> Token:
        var t = Token()
        t.kind = TOK_PUNCT
        t.ch = ch
        t.joint = joint
        return t^

    @staticmethod
    def group(delim: Int, var children: List[Token]) -> Token:
        var t = Token()
        t.kind = TOK_GROUP
        t.delim = delim
        t.children = children^
        return t^

    def is_ident(self, expected: String) -> Bool:
        """Rust `Token::is_ident`."""
        return self.kind == TOK_IDENT and self.text == expected

    def is_punct(self, expected: Int) -> Bool:
        """Rust `Token::is_punct`."""
        return self.kind == TOK_PUNCT and self.ch == expected

    def __eq__(self, other: Self) -> Bool:
        if self.kind != other.kind:
            return False
        if self.kind == TOK_IDENT or self.kind == TOK_LIFETIME:
            return self.text == other.text
        if self.kind == TOK_LIT:
            return self.lit == other.lit and self.text == other.text and self.suffix == other.suffix
        if self.kind == TOK_PUNCT:
            return self.ch == other.ch and self.joint == other.joint
        if self.delim != other.delim or len(self.children) != len(other.children):
            return False
        for i in range(len(self.children)):
            if not (self.children[i] == other.children[i]):
                return False
        return True


# --- byte and code point helpers -------------------------------------------------------------------


def _char_len(lead: UInt8) -> Int:
    """UTF-8 length of the character whose first byte is `lead`."""
    var c = Int(lead)
    if c < 0x80:
        return 1
    if c < 0xE0:
        return 2
    if c < 0xF0:
        return 3
    return 4


def _cp_at(src: String, i: Int) -> Tuple[Int, Int]:
    """(code point, byte length) of the character starting at byte `i` (requires i < len)."""
    var b = src.as_bytes()
    var n = _char_len(b[i])
    if n == 1:
        return (Int(b[i]), 1)
    var cp = Int(b[i]) & (0xFF >> (n + 1))
    for k in range(1, n):
        cp = (cp << 6) | (Int(b[i + k]) & 0x3F)
    return (cp, n)


def _sub(s: String, a: Int, b: Int) -> String:
    """Byte range `s[a..b]` (a and b on character boundaries)."""
    var bytes = s.as_bytes()
    return String(unsafe_from_utf8=bytes[a:b])


def _byte(src: String, i: Int) -> Int:
    """Byte at `i`, or -1 past the end (Rust `bytes.get(i)`)."""
    var b = src.as_bytes()
    if i < 0 or i >= len(b):
        return -1
    return Int(b[i])


def _is_ws(cp: Int) -> Bool:
    """Rust `char::is_whitespace`."""
    if cp == 32 or (cp >= 9 and cp <= 13):
        return True
    if cp == 0x85 or cp == 0xA0 or cp == 0x1680 or cp == 0x2028 or cp == 0x2029:
        return True
    if cp == 0x202F or cp == 0x205F or cp == 0x3000:
        return True
    return cp >= 0x2000 and cp <= 0x200A


def _is_ident_start(cp: Int) -> Bool:
    return cp == 95 or is_alphabetic_cp(UInt32(cp))


def _is_ident_continue(cp: Int) -> Bool:
    return cp == 95 or is_alphabetic_cp(UInt32(cp)) or (cp >= 48 and cp <= 57)


def _is_punct(cp: Int) -> Bool:
    """Rust `is_punct`: the ASCII operator and punctuation characters the lexer emits as Punct."""
    var s = "!#$%&*+,-./:;<=>?@^|~"
    var b = s.as_bytes()
    for k in range(len(b)):
        if Int(b[k]) == cp:
            return True
    return False


def _is_rust_joint(a: Int, b: Int) -> Bool:
    """Rust `is_rust_joint`: two-character operators that make the first punct joint."""
    var pairs = List[String]()
    pairs.append("::")
    pairs.append("->")
    pairs.append("=>")
    pairs.append("..")
    pairs.append(".=")
    pairs.append("==")
    pairs.append("!=")
    pairs.append("<=")
    pairs.append(">=")
    pairs.append("&&")
    pairs.append("||")
    pairs.append("<<")
    pairs.append(">>")
    pairs.append("+=")
    pairs.append("-=")
    pairs.append("*=")
    pairs.append("/=")
    pairs.append("%=")
    pairs.append("^=")
    pairs.append("&=")
    pairs.append("|=")
    pairs.append("<-")
    var want = String(chr(a)) + String(chr(b))
    for k in range(len(pairs)):
        if pairs[k] == want:
            return True
    return False


def _canonical_ident(name: String) -> String:
    """Rust `canonical_ident`: strip a leading `r#`."""
    if name.byte_length() >= 2 and _sub(name, 0, 2) == "r#":
        return _sub(name, 2, name.byte_length())
    return name


def _strip_one_of(s: String, chars: String) -> String:
    """Rust `strip_prefix([c1, c2, ...])`: drop one leading character from `chars`, else `s`."""
    if s.byte_length() == 0:
        return s
    var first = _byte(s, 0)
    var cb = chars.as_bytes()
    for k in range(len(cb)):
        if Int(cb[k]) == first:
            return _sub(s, 1, s.byte_length())
    return s


def _scan_ident_end(src: String, start: Int) -> Int:
    """Rust `scan_ident_end`: end of an identifier starting at `start` (== start when none)."""
    var end = start
    if end >= src.byte_length():
        return end
    var first = _cp_at(src, end)
    if _is_ident_start(first[0]):
        end += first[1]
        while end < src.byte_length():
            var c = _cp_at(src, end)
            if _is_ident_continue(c[0]):
                end += c[1]
            else:
                break
    return end


# --- string literal helpers -------------------------------------------------------------------------


def _str_lit_body(raw: String) -> Tuple[Bool, String]:
    """Rust `str_lit_body`: (is_raw, body) of a string literal's source text."""
    if raw.byte_length() > 0 and _byte(raw, 0) == ord("r"):
        var after_r = _sub(raw, 1, raw.byte_length())
        var hashes = 0
        while hashes < after_r.byte_length() and _byte(after_r, hashes) == ord("#"):
            hashes += 1
        var start = 2 + hashes
        var end = raw.byte_length() - (1 + hashes) if raw.byte_length() >= 1 + hashes else 0
        if start <= end and end <= raw.byte_length():
            return (True, _sub(raw, start, end))
        return (True, String())
    if raw.byte_length() >= 2 and _byte(raw, 0) == ord('"') and _byte(raw, raw.byte_length() - 1) == ord('"'):
        return (False, _sub(raw, 1, raw.byte_length() - 1))
    return (False, raw)


def _take_fmt_param(s: String, mut out: Set[String]) -> String:
    """Rust `take_fmt_param`: records a `name$` width or precision argument and returns the rest."""
    var had_raw = s.byte_length() >= 2 and _sub(s, 0, 2) == "r#"
    var ident_start = 2 if had_raw else 0
    var end = _scan_ident_end(s, ident_start)
    if end > ident_start and _byte(s, end) == ord("$"):
        out.add(_sub(s, ident_start, end))
        return _sub(s, end + 1, s.byte_length())
    if not had_raw:
        var digits = 0
        while digits < s.byte_length() and _byte(s, digits) >= 48 and _byte(s, digits) <= 57:
            digits += 1
        if digits > 0:
            if _byte(s, digits) == ord("$"):
                return _sub(s, digits + 1, s.byte_length())
            return _sub(s, digits, s.byte_length())
    return s


def _collect_format_str_idents(raw: String, mut out: Set[String]):
    """Rust `collect_format_str_idents`: identifiers named by `{name}` and `{:name$}` placeholders."""
    var lit = _str_lit_body(raw)
    var is_raw = lit[0]
    var body = lit[1]
    var n = body.byte_length()
    var i = 0
    while i < n:
        var bi = _byte(body, i)
        if not is_raw and bi == ord("\\"):
            i += 1
            if _byte(body, i) == ord("u") and _byte(body, i + 1) == ord("{"):
                i += 2
                while i < n and _byte(body, i) != ord("}"):
                    i += 1
                if i < n:
                    i += 1
            elif i < n:
                i += _char_len(body.as_bytes()[i])
            continue
        if bi == ord("}"):
            i += 1
            if _byte(body, i) == ord("}"):
                i += 1
            continue
        if bi != ord("{"):
            i += 1
            continue
        if _byte(body, i + 1) == ord("{"):
            i += 2
            continue
        var start = i + 1
        var j = start
        while j < n and _byte(body, j) != ord("}") and _byte(body, j) != ord("{"):
            if not is_raw and _byte(body, j) == ord("\\"):
                j += 1
                if j < n:
                    j += _char_len(body.as_bytes()[j])
            else:
                j += 1
        if j >= n:
            break
        if _byte(body, j) == ord("{"):
            i = j
            continue
        var placeholder = _sub(body, start, j)
        var colon = -1
        var pb = placeholder.as_bytes()
        for k in range(len(pb)):
            if Int(pb[k]) == ord(":"):
                colon = k
                break
        var arg = placeholder if colon < 0 else _sub(placeholder, 0, colon)
        var has_spec = colon >= 0
        var spec = String() if colon < 0 else _sub(placeholder, colon + 1, placeholder.byte_length())
        var ident = _canonical_ident(String(arg.strip()))
        if ident.byte_length() > 0 and _scan_ident_end(ident, 0) == ident.byte_length():
            out.add(ident)
        if has_spec:
            var fill_end = 0
            if not is_raw and spec.byte_length() >= 2 and _byte(spec, 0) == ord("\\"):
                fill_end = 1 + _char_len(spec.as_bytes()[1])
            elif spec.byte_length() > 0:
                fill_end = _char_len(spec.as_bytes()[0])
            # Rust: `spec[fill_end..].strip_prefix(['<', '^', '>'])`, else `spec.strip_prefix(...)`.
            var after_fill = _sub(spec, fill_end, spec.byte_length())
            var s = _strip_one_of(after_fill, "<^>")
            if s == after_fill:
                s = _strip_one_of(spec, "<^>")
            s = _strip_one_of(s, "+-")
            s = _strip_one_of(s, "#")
            s = _strip_one_of(s, "0")
            s = _take_fmt_param(s, out)
            if _byte(s, 0) == ord(".") and s.byte_length() > 0:
                var after_dot = _sub(s, 1, s.byte_length())
                if _byte(after_dot, 0) != ord("*"):
                    _ = _take_fmt_param(after_dot, out)
        i = j + 1


def _collect_idents_into(tokens: List[Token], mut out: Set[String]):
    """Rust `collect_idents`: canonical identifier names, including those named in format strings."""
    for k in range(len(tokens)):
        var kind = tokens[k].kind
        if kind == TOK_IDENT:
            out.add(_canonical_ident(tokens[k].text))
        elif kind == TOK_LIT:
            if tokens[k].lit == LIT_STR:
                _collect_format_str_idents(tokens[k].text, out)
        elif kind == TOK_GROUP:
            _collect_idents_into(tokens[k].children, out)


def collect_idents(tokens: List[Token], mut out: Set[String]):
    """Rust `collect_idents`."""
    _collect_idents_into(tokens, out)


def canonical_ident(name: String) -> String:
    """Rust `canonical_ident`."""
    return _canonical_ident(name)


# --- token predicates -------------------------------------------------------------------------------


def is_single_punct(tokens: List[Token], idx: Int, ch: Int) -> Bool:
    """Rust `is_single_punct`: `ch` at `idx`, not joint, and not the tail of a joint `ch` pair."""
    if idx < 0 or idx >= len(tokens):
        return False
    if not (tokens[idx].kind == TOK_PUNCT and not tokens[idx].joint and tokens[idx].ch == ch):
        return False
    if idx == 0:
        return True
    return not (tokens[idx - 1].kind == TOK_PUNCT and tokens[idx - 1].joint and tokens[idx - 1].ch == ch)


def is_standalone_punct(tokens: List[Token], idx: Int, ch: Int) -> Bool:
    """Rust `is_standalone_punct`: `ch` at `idx`, not joint, and not preceded by any joint punct."""
    if idx < 0 or idx >= len(tokens):
        return False
    if not (tokens[idx].kind == TOK_PUNCT and not tokens[idx].joint and tokens[idx].ch == ch):
        return False
    if idx == 0:
        return True
    return not (tokens[idx - 1].kind == TOK_PUNCT and tokens[idx - 1].joint)


def is_punct_pair(tokens: List[Token], idx: Int, a: Int, b: Int) -> Bool:
    """Rust `is_punct_pair`: joint `a` at `idx`, then any `b` punct at `idx + 1`."""
    if idx < 0 or idx + 1 >= len(tokens):
        return False
    return (
        tokens[idx].kind == TOK_PUNCT
        and tokens[idx].joint
        and tokens[idx].ch == a
        and tokens[idx + 1].kind == TOK_PUNCT
        and tokens[idx + 1].ch == b
    )


def is_exact_punct_pair(tokens: List[Token], idx: Int, a: Int, b: Int) -> Bool:
    """Rust `is_exact_punct_pair`: a joint pair not extended by a preceding joint punct or a joint tail."""
    if not is_punct_pair(tokens, idx, a, b):
        return False
    if not (tokens[idx + 1].kind == TOK_PUNCT and not tokens[idx + 1].joint):
        return False
    return idx == 0 or not (tokens[idx - 1].kind == TOK_PUNCT and tokens[idx - 1].joint)


# --- rendering --------------------------------------------------------------------------------------


def render_tokens(tokens: List[Token]) -> String:
    """Rust `render_tokens`: canonical one-line rendering."""
    var out = String()
    write_tokens(tokens, out)
    return out


def write_tokens(tokens: List[Token], mut out: String):
    """Rust `write_tokens`: tokens separated by one space, except after a joint punct."""
    var prev_joint = False
    for idx in range(len(tokens)):
        if idx > 0 and not prev_joint:
            out += " "
        prev_joint = tokens[idx].kind == TOK_PUNCT and tokens[idx].joint
        var kind = tokens[idx].kind
        if kind == TOK_IDENT:
            out += tokens[idx].text
        elif kind == TOK_LIFETIME:
            out += "'"
            out += tokens[idx].text
        elif kind == TOK_LIT:
            out += tokens[idx].text
        elif kind == TOK_PUNCT:
            out += String(chr(tokens[idx].ch))
        elif tokens[idx].delim == DELIM_PAREN:
            out += "("
            write_tokens(tokens[idx].children, out)
            out += ")"
        elif tokens[idx].delim == DELIM_BRACKET:
            out += "["
            write_tokens(tokens[idx].children, out)
            out += "]"
        else:
            if len(tokens[idx].children) == 0:
                out += "{}"
            else:
                out += "{ "
                write_tokens(tokens[idx].children, out)
                out += " }"


# --- lexer ------------------------------------------------------------------------------------------


def _debug_str(text: String) -> String:
    """Rust `{:?}` of a `&str` (the escapes used by doc attributes)."""
    var out = String('"')
    var b = text.as_bytes()
    var hex = "0123456789abcdef"
    var hb = hex.as_bytes()
    var i = 0
    while i < len(b):
        var c = Int(b[i])
        if c == ord('"'):
            out += '\\"'
        elif c == ord("\\"):
            out += "\\\\"
        elif c == 10:
            out += "\\n"
        elif c == 13:
            out += "\\r"
        elif c == 9:
            out += "\\t"
        elif c == 0:
            out += "\\0"
        elif c < 0x20 or c == 0x7F:
            out += "\\u{"
            out += String(chr(Int(hb[c >> 4])))
            out += String(chr(Int(hb[c & 15])))
            out += "}"
        else:
            var n = _char_len(b[i])
            out += _sub(text, i, i + n)
            i += n
            continue
        i += 1
    out += '"'
    return out


def _push_doc_attr(mut out: List[Token], inner: Bool, text: String):
    """Rust `push_doc_attr`: `#[doc = "..."]` (or `#![doc = ...]`) as tokens."""
    out.append(Token.punct(ord("#"), False))
    if inner:
        out.append(Token.punct(ord("!"), False))
    var children = List[Token]()
    children.append(Token.ident("doc"))
    children.append(Token.punct(ord("="), False))
    children.append(Token.lit_of(LIT_STR, _debug_str(text)))
    out.append(Token.group(DELIM_BRACKET, children^))


def _scan_raw_string(src: String, pos: Int) raises -> Optional[Tuple[Int, Int]]:
    """Rust `scan_raw_string`: (literal kind, end) of a raw string starting at `pos`, or None."""
    var rest_b = _byte(src, pos)
    var rest_b2 = _byte(src, pos + 1)
    var is_br = rest_b == ord("b") and rest_b2 == ord("r")
    var is_cr = rest_b == ord("c") and rest_b2 == ord("r")
    if not (is_br or is_cr or rest_b == ord("r")):
        return None
    var prefix_len = 2 if (is_br or is_cr) else 1
    var kind = LIT_BYTESTR if is_br else (LIT_CSTR if is_cr else LIT_STR)
    var hashes = 0
    while _byte(src, pos + prefix_len + hashes) == ord("#"):
        hashes += 1
    if _byte(src, pos + prefix_len + hashes) != ord('"'):
        return None
    var n = src.byte_length()
    var i = pos + prefix_len + hashes + 1
    var b = src.as_bytes()
    while i < n:
        if Int(b[i]) == ord('"') and i + 1 + hashes <= n:
            var all_hash = True
            for k in range(hashes):
                if Int(b[i + 1 + k]) != ord("#"):
                    all_hash = False
                    break
            if all_hash:
                return Optional[Tuple[Int, Int]]((kind, i + 1 + hashes))
        i += 1
    raise Error("unterminated raw string literal")


def _scan_quoted_string(src: String, quote_pos: Int) raises -> Int:
    """Rust `scan_quoted_string`: end (after the closing quote) of a string opened at `quote_pos`."""
    var i = quote_pos + 1
    var n = src.byte_length()
    var b = src.as_bytes()
    while i < n:
        var c = Int(b[i])
        if c == ord("\\"):
            i += 1
            if i >= n:
                raise Error("unterminated string escape")
            i += _char_len(b[i])
            continue
        if c == ord('"'):
            return i + 1
        i += _char_len(b[i])
    raise Error("unterminated string literal")


def _scan_char_lit(src: String, quote_pos: Int) raises -> Optional[Int]:
    """Rust `scan_char_lit`: end of a character literal opened at `quote_pos`, or None."""
    var i = quote_pos + 1
    var n = src.byte_length()
    if i >= n:
        raise Error("unterminated character literal")
    var first = _cp_at(src, i)
    if first[0] == ord("\\"):
        i += 1
        if i >= n:
            raise Error("unterminated character escape")
        var esc = _cp_at(src, i)
        i += esc[1]
        if esc[0] == ord("u"):
            if _byte(src, i) != ord("{"):
                raise Error("invalid unicode escape")
            i += 1
            while i < n and _byte(src, i) != ord("}"):
                i += _char_len(src.as_bytes()[i])
            if _byte(src, i) != ord("}"):
                raise Error("unterminated unicode escape")
            i += 1
        elif esc[0] == ord("x"):
            var h1 = _byte(src, i)
            var h2 = _byte(src, i + 1)
            if not (_is_hex(h1) and _is_hex(h2)):
                raise Error("invalid hex escape")
            i += 2
        if _byte(src, i) != ord("'"):
            raise Error("unterminated character literal")
        return i + 1
    if first[0] == ord("'") or first[0] == 10 or first[0] == 13 or first[0] == 9:
        return None
    var after = i + first[1]
    if _byte(src, after) == ord("'"):
        return after + 1
    return None


def _is_hex(b: Int) -> Bool:
    return (b >= 48 and b <= 57) or (b >= 97 and b <= 102) or (b >= 65 and b <= 70)


def _scan_number(src: String, start: Int) raises -> Tuple[Int, String, Int]:
    """Rust `scan_number`: (LIT_INT or LIT_FLOAT, suffix, end)."""
    var i = start
    var n = src.byte_length()
    var b = src.as_bytes()
    if _byte(src, i) == ord("0") and (_byte(src, i + 1) == ord("x") or _byte(src, i + 1) == ord("o") or _byte(src, i + 1) == ord("b")):
        var base = _byte(src, i + 1)
        i += 2
        var digits_start = i
        var has_digit = False
        while i < n:
            var c = Int(b[i])
            var ok = _is_hex(c) if base == ord("x") else ((c >= 48 and c <= 55) if base == ord("o") else (c == 48 or c == 49))
            if ok:
                has_digit = True
                i += 1
            elif c == ord("_"):
                i += 1
            else:
                break
        if i == digits_start or not has_digit:
            raise Error("missing digits in numeric literal")
        var suf_end = _scan_ident_end(src, i)
        return (LIT_INT, _sub(src, i, suf_end), suf_end)

    while i < n and ((Int(b[i]) >= 48 and Int(b[i]) <= 57) or Int(b[i]) == ord("_")):
        i += 1
    var is_float = False
    if _byte(src, i) == ord(".") and _byte(src, i + 1) != ord("."):
        var dot_next_ok = i + 1 >= n
        if not dot_next_ok:
            dot_next_ok = not _is_ident_start(_cp_at(src, i + 1)[0])
        if dot_next_ok:
            is_float = True
            i += 1
            while i < n and ((Int(b[i]) >= 48 and Int(b[i]) <= 57) or Int(b[i]) == ord("_")):
                i += 1
    if _byte(src, i) == ord("e") or _byte(src, i) == ord("E"):
        is_float = True
        i += 1
        if _byte(src, i) == ord("+") or _byte(src, i) == ord("-"):
            i += 1
        var has_exp = False
        while i < n and ((Int(b[i]) >= 48 and Int(b[i]) <= 57) or Int(b[i]) == ord("_")):
            if Int(b[i]) >= 48 and Int(b[i]) <= 57:
                has_exp = True
            i += 1
        if not has_exp:
            raise Error("missing exponent digits in float literal")
    var suf_end = _scan_ident_end(src, i)
    var suffix = _sub(src, i, suf_end)
    if suffix == "f32" or suffix == "f64":
        is_float = True
    var kind = LIT_FLOAT if is_float else LIT_INT
    return (kind, suffix, suf_end)


def lex(src: String) raises -> List[Token]:
    """Rust `lex`: tokens of `src` with balanced delimiters grouped. Raises `Error` with the GuardError message."""
    var n = src.byte_length()
    var b = src.as_bytes()
    var pos = 0
    # frames[0] is the root (delim -1 is not used; its kind is TOK_GROUP with a sentinel delim).
    var frames = List[Token]()
    frames.append(Token.group(-1, List[Token]()))

    while pos < n:
        var ch = _cp_at(src, pos)
        var cp = ch[0]
        if _is_ws(cp):
            pos += ch[1]
            continue

        if pos + 1 < n and Int(b[pos]) == ord("/") and Int(b[pos + 1]) == ord("/"):
            var line_end = n
            var k = pos
            while k < n:
                if Int(b[k]) == 10:
                    line_end = k
                    break
                k += 1
            var body_end = line_end
            if body_end > pos and Int(b[body_end - 1]) == 13:
                body_end -= 1
            var body = _sub(src, pos, body_end)
            var top = len(frames) - 1
            if body.byte_length() >= 3 and _sub(body, 0, 3) == "///" and (body.byte_length() == 3 or _byte(body, 3) != ord("/")):
                _push_doc_attr(frames[top].children, False, _sub(body, 3, body.byte_length()))
            elif body.byte_length() >= 3 and _sub(body, 0, 3) == "//!":
                _push_doc_attr(frames[top].children, True, _sub(body, 3, body.byte_length()))
            pos = line_end + 1 if line_end < n else line_end
            continue

        if pos + 1 < n and Int(b[pos]) == ord("/") and Int(b[pos + 1]) == ord("*"):
            var start = pos
            pos += 2
            var depth = 1
            while pos < n and depth > 0:
                if Int(b[pos]) == ord("/") and _byte(src, pos + 1) == ord("*"):
                    depth += 1
                    pos += 2
                elif Int(b[pos]) == ord("*") and _byte(src, pos + 1) == ord("/"):
                    depth -= 1
                    pos += 2
                else:
                    pos += _char_len(b[pos])
            if depth != 0:
                raise Error("unterminated block comment")
            var comment = _sub(src, start, pos)
            var top = len(frames) - 1
            var clen = comment.byte_length()
            if clen >= 5 and _sub(comment, 0, 3) == "/**" and not (clen >= 4 and _sub(comment, 0, 4) == "/***"):
                _push_doc_attr(frames[top].children, False, _sub(comment, 3, clen - 2))
            elif clen >= 5 and _sub(comment, 0, 3) == "/*!":
                _push_doc_attr(frames[top].children, True, _sub(comment, 3, clen - 2))
            continue

        if ch[0] == ord("(") or ch[0] == ord("[") or ch[0] == ord("{"):
            var delim = DELIM_PAREN
            if ch[0] == ord("["):
                delim = DELIM_BRACKET
            elif ch[0] == ord("{"):
                delim = DELIM_BRACE
            frames.append(Token.group(delim, List[Token]()))
            pos += 1
            continue

        if ch[0] == ord(")") or ch[0] == ord("]") or ch[0] == ord("}"):
            var expected = DELIM_PAREN
            if ch[0] == ord("]"):
                expected = DELIM_BRACKET
            elif ch[0] == ord("}"):
                expected = DELIM_BRACE
            if len(frames) == 0:
                raise Error("unmatched closing delimiter")
            var frame = frames.pop()
            if frame.delim != expected or frame.kind != TOK_GROUP or frame.delim < 0:
                raise Error("mismatched or unmatched closing delimiter")
            var top = len(frames) - 1
            frames[top].children.append(Token.group(expected, frame.children.copy()))
            pos += 1
            continue

        var raw = _scan_raw_string(src, pos)
        if raw:
            var rk = raw.value()
            var top = len(frames) - 1
            frames[top].children.append(Token.lit_of(rk[0], _sub(src, pos, rk[1])))
            pos = rk[1]
            continue

        var is_str_start = ch[0] == ord('"') or (pos + 1 < n and Int(b[pos]) == ord("b") and Int(b[pos + 1]) == ord('"')) or (pos + 1 < n and Int(b[pos]) == ord("c") and Int(b[pos + 1]) == ord('"'))
        if is_str_start:
            var kind = LIT_STR
            var quote_pos = pos
            if ch[0] == ord("b"):
                kind = LIT_BYTESTR
                quote_pos = pos + 1
            elif ch[0] == ord("c"):
                kind = LIT_CSTR
                quote_pos = pos + 1
            var end = _scan_quoted_string(src, quote_pos)
            var top = len(frames) - 1
            frames[top].children.append(Token.lit_of(kind, _sub(src, pos, end)))
            pos = end
            continue

        if pos + 1 < n and Int(b[pos]) == ord("b") and Int(b[pos + 1]) == ord("'"):
            var end_b = _scan_char_lit(src, pos + 1)
            if not end_b:
                raise Error("invalid byte literal")
            var top = len(frames) - 1
            frames[top].children.append(Token.lit_of(LIT_BYTE, _sub(src, pos, end_b.value())))
            pos = end_b.value()
            continue

        if ch[0] == ord("'"):
            var end_c = _scan_char_lit(src, pos)
            var top = len(frames) - 1
            if end_c:
                frames[top].children.append(Token.lit_of(LIT_CHAR, _sub(src, pos, end_c.value())))
                pos = end_c.value()
                continue
            var lt_start = pos + 1
            var lt_end = _scan_ident_end(src, lt_start + 2) if (pos + 3 <= n and _sub(src, lt_start, lt_start + 2) == "r#") else _scan_ident_end(src, lt_start)
            if lt_end == lt_start:
                raise Error("invalid lifetime or character literal")
            frames[top].children.append(Token.lifetime(_sub(src, lt_start, lt_end)))
            pos = lt_end
            continue

        if pos + 1 < n and Int(b[pos]) == ord("r") and Int(b[pos + 1]) == ord("#"):
            var end_r = _scan_ident_end(src, pos + 2)
            if end_r > pos + 2:
                var top = len(frames) - 1
                frames[top].children.append(Token.ident(_sub(src, pos, end_r)))
                pos = end_r
                continue

        if _is_ident_start(cp):
            var end_w = _scan_ident_end(src, pos)
            var word = _sub(src, pos, end_w)
            var top = len(frames) - 1
            if word == "true" or word == "false":
                frames[top].children.append(Token.lit_of(LIT_BOOL, word))
            else:
                frames[top].children.append(Token.ident(word))
            pos = end_w
            continue

        if cp >= 48 and cp <= 57:
            var num = _scan_number(src, pos)
            var top = len(frames) - 1
            frames[top].children.append(Token.lit_of(num[0], _sub(src, pos, num[2]), num[1]))
            pos = num[2]
            continue

        if _is_punct(cp):
            pos += 1
            var joint = False
            if pos < n:
                var after_c = _cp_at(src, pos)
                var after_is_comment = (
                    pos + 1 < n and Int(b[pos]) == ord("/") and (Int(b[pos + 1]) == ord("/") or Int(b[pos + 1]) == ord("*"))
                )
                joint = not after_is_comment and _is_rust_joint(cp, after_c[0])
            var top = len(frames) - 1
            frames[top].children.append(Token.punct(cp, joint))
            continue

        raise Error("unexpected character `" + String(chr(cp)) + "`")

    if len(frames) != 1:
        raise Error("unclosed delimiter")
    return frames[0].children.copy()
