# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-highlights/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pierre's Highlights as Mojo: `Lang`, `Token`, and the stateless `Highlighter` (Rust's `Highlighter::highlight`).

Native targets interpret upstream's `highlights.wasm` (`wasm_interp.mojo`) over the module's linear memory
(`rt.mojo`). `Lang::AUTO` runs the universal fallback (`auto/`). The browser bridge, the wasmi host and the
session (incremental, viewport-prioritized) API are not ported here.

`highlight_records` is rt.rs's `Wasm::highlight_records`; it lives here because `rt.mojo` cannot import
the generated module (which imports `rt.mojo`).
"""

from rune_unicode.utf8 import utf8_len
from rune_highlights.token import Token
from rune_highlights.auto.types import AutoRun
from rune_highlights.auto.mod import highlight_auto
from rune_highlights.wasm_interp import Wasm, wasm_new, wasm_highlight, wasm_input_ptr
from rune_highlights.rt import PAGE, MAX_PAGES, trap, disable_embedded_aliases
from rune_highlights.langs import NAME_COUNT, lookup_alias_ignore_ascii_case, lang_name, aliases, token_name, lookup_token, TOKEN_COUNT

comptime AUTO_ID: UInt8 = 255
comptime PLAIN_ID: UInt8 = 0
comptime RECORDS: UInt8 = 3
comptime SLACK = 96
comptime KEEP_PAGES = 32
comptime TokenRun = AutoRun


def is_disabled_lang_id(id: UInt8) -> Bool:
    """Languages disabled upstream: `asciidoc` (9), `imba` (80), `marko` (105), `rst` (143)."""
    return id == 9 or id == 80 or id == 105 or id == 143


@fieldwise_init
struct Lang(Copyable, ImplicitlyCopyable, Equatable):
    """A language Highlights lexes: `lang_auto()`, `lang_plain()`, or a lexer id."""

    var id: UInt8

    def __eq__(self, other: Lang) -> Bool:
        return self.id == other.id

    def __ne__(self, other: Lang) -> Bool:
        return self.id != other.id

    def is_disabled(self) -> Bool:
        return is_disabled_lang_id(self.id)


def lang_plain() -> Lang:
    return Lang(PLAIN_ID)


def lang_auto() -> Lang:
    return Lang(AUTO_ID)


def lang_from_name(name: String) -> Optional[Lang]:
    """The language `name` names (ignoring ASCII case): Highlights' names and aliases, minus disabled ones."""
    var id = lookup_alias_ignore_ascii_case(name)
    if id < 0 or is_disabled_lang_id(UInt8(id)):
        return None
    return Lang(UInt8(id))


def lang_name_of(lang: Lang) -> String:
    """The language's main name (`typescript`, `cpp`, `auto`, `plain`)."""
    if lang.id == AUTO_ID:
        return String("auto")
    return lang_name(Int(lang.id))


def lang_all() -> List[Lang]:
    """Every language with a lexer, in Highlights' order."""
    var out = List[Lang]()
    for i in range(1, NAME_COUNT):
        if not is_disabled_lang_id(UInt8(i)):
            out.append(Lang(UInt8(i)))
    return out^


def token_name_of(tok: Token) -> String:
    """Zed's capture name (`keyword.control`, `punctuation.bracket`)."""
    return token_name(Int(tok.id))


def token_from_name(name: String) -> Optional[Token]:
    var id = lookup_token(name)
    if id < 0:
        return None
    return Token(UInt8(id))


# ---------------------------------------------------------------- module call

def highlight_records(mut m: Wasm, lang: Lang, src: List[UInt8]) raises -> List[UInt8]:
    """Runs the lexer for `lang` on `src`; returns the raw `(utf16_end u32, token u32)` records."""
    if lang.id == PLAIN_ID or lang.is_disabled() or Int(lang.id) >= NAME_COUNT:
        trap()
    var input = Int(wasm_input_ptr(m).cast[DType.uint32]())
    var n = len(src)
    if n > 0xFFFFFFFF:
        trap()
    var pages = (input + n + SLACK + PAGE - 1) // PAGE
    if pages > MAX_PAGES:
        trap()
    var need = pages * PAGE
    if len(m.mem) < need:
        m.mem.resize(need, UInt8(0))
    for k in range(n):
        m.mem[input + k] = src[k]
    m.mem[input + n] = 0
    m.mem[0] = lang.id
    m.mem[1] = RECORDS
    var ln = UInt32(n)
    for k in range(4):
        m.mem[2 + k] = UInt8((ln >> UInt32(8 * k)).cast[DType.uint8]())
    wasm_highlight(m)
    var at = _word(m.mem, 6)
    var cnt = _word(m.mem, 10)
    var end = at + cnt
    if end > len(m.mem):
        trap()
    var out = List[UInt8]()
    for k in range(at, end):
        out.append(m.mem[k])
    return out^


def _word(mem: List[UInt8], at: Int) -> Int:
    return Int(mem[at]) | (Int(mem[at + 1]) << 8) | (Int(mem[at + 2]) << 16) | (Int(mem[at + 3]) << 24)


def _le32(rec: List[UInt8], at: Int) -> UInt32:
    return (
        UInt32(rec[at])
        | (UInt32(rec[at + 1]) << 8)
        | (UInt32(rec[at + 2]) << 16)
        | (UInt32(rec[at + 3]) << 24)
    )


def _find_eol(src: List[UInt8], lo: Int, hi: Int) -> Int:
    """Offset (relative to `lo`) of the first `\\n` or `\\r` in `src[lo:hi]`, or `hi - lo`."""
    for k in range(lo, hi):
        if src[k] == 10 or src[k] == 13:
            return k - lo
    return hi - lo


def _push_non_eol_runs(mut out: List[TokenRun], src: List[UInt8], lo: Int, hi: Int, tok: Token):
    var off = 0
    var span = hi - lo
    while off < span:
        var rel = _find_eol(src, lo + off, hi)
        if rel > 0:
            out.append(TokenRun(lo + off, lo + off + rel, tok))
        off += rel + 1


def push_runs_bytes(mut out: List[TokenRun], src: List[UInt8], records: List[UInt8]):
    """Appends the typed runs of `records` as UTF-8 byte ranges of `src` (rt's `push_runs_bytes`)."""
    var cur_byte = 0
    var cur_unit = 0
    var start = 0
    var count = len(records) // 8
    for r in range(count):
        var end_u16 = Int(_le32(records, 8 * r))
        var ty = Int(_le32(records, 8 * r + 4))
        # Utf16Cursor::byte_at, walking forward from the last position
        if end_u16 > cur_unit:
            while cur_unit < end_u16 and cur_byte < len(src):
                var l = utf8_len(src[cur_byte])
                var units = 2 if l == 4 else 1
                cur_unit += units
                cur_byte += l
        var end = cur_byte
        if end < start:
            end = start
        if ty == 0xFFFFFFFF:
            start = end
            continue
        if ty != 0 and end > start and ty < TOKEN_COUNT:
            _push_non_eol_runs(out, src, start, end, Token(UInt8(ty)))
        start = end


# ---------------------------------------------------------------- Highlighter

struct Highlighter(Movable):
    """The lexers' memory, reused from call to call (one per thread). `highlight` returns the token runs."""

    var wasm: Optional[Wasm]

    def __init__(out self):
        self.wasm = None

    def shrink_idle(mut self):
        self.wasm = None

    def highlight_checked_into(mut self, lang: Lang, src: List[UInt8], mut out: List[TokenRun]) raises -> Bool:
        """Writes `src`'s token runs for `lang` into `out`; returns `True` when the result is provisional
        (a lexer trap, but not an out-of-fuel run, which is settled)."""
        out.clear()
        if lang.id == PLAIN_ID or lang.is_disabled() or len(src) == 0:
            return False
        if lang.id == AUTO_ID:
            var runs = highlight_auto(src)
            for r in runs:
                out.append(r.copy())
            return False
        if not self.wasm:
            var w = wasm_new()
            if not disable_embedded_aliases(w.mem):
                trap()
            self.wasm = w^
        var w = self.wasm.take()
        try:
            var records = highlight_records(w, lang, src)
            push_runs_bytes(out, src, records)
            if len(w.mem) <= KEEP_PAGES * PAGE:
                self.wasm = w^
            return False
        except:
            var out_of_fuel = w.fuel < 0
            out.clear()
            return not out_of_fuel

    def highlight(mut self, lang: Lang, src: List[UInt8]) raises -> List[TokenRun]:
        var out = List[TokenRun]()
        _ = self.highlight_checked_into(lang, src, out)
        return out^
