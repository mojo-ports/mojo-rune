# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-hunspell/src/aff/parse.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Streaming `.aff` directive parser backed by an explicit multi-line block state machine."""

from std.collections import Dict

from rune_hunspell.hunspell_aff import (
    AffixData,
    AffixTable,
    BreakAnchor,
    BreakRule,
    CompoundAtom,
    CompoundQuant,
    CompoundRuleTable,
    ConvRule,
    ConvTable,
    KeyTable,
    MapTable,
    RepRule,
    RepTable,
    SpecialFlags,
    parse_ignore_chars,
    push_default_breaks,
    strip_affix_ignores,
    DEFAULT_COMPOUND_MIN,
    DEFAULT_MAX_DIFF,
    DEFAULT_MAX_NGRAM_SUGS,
)
from rune_hunspell.hunspell_condition import AffixRule, Condition, ConditionPool
from rune_hunspell.hunspell_error import (
    MAX_AFFIX_RULES,
    MAX_ARENA_BYTES,
    MAX_BREAK_RULES,
    MAX_COMPOUND_ATOMS_PER_RULE,
    MAX_COMPOUND_RULE_ATOMS,
    MAX_COMPOUND_RULES,
    MAX_CONV_RULES,
    MAX_MAP_GROUPS,
    MAX_REP_RULES,
    HunspellError,
    HunspellErrorKind,
)
from rune_hunspell.hunspell_flags import (
    EMPTY_FLAG_SET,
    Flag,
    FlagMode,
    FlagSetPool,
    decode_raw_single_flag,
    decode_single_flag,
    flag_mode_parse,
    push_flag_alias,
    resolve_flag_set,
)
from rune_hunspell.hunspell_util import (
    Buf,
    Lines,
    SV,
    Words,
    is_ascii_digit,
    parse_unsigned,
    sv_is,
    utf8_len,
)


enum BlockKind(Copyable, ImplicitlyCopyable, Equatable):
    case Empty
    case Affix
    case Table


enum TableKind(Copyable, ImplicitlyCopyable, Equatable):
    case Af
    case Break
    case CompoundRule
    case Iconv
    case Oconv
    case Rep
    case Map


def table_keyword(kind: TableKind) -> StaticString:
    match kind:
        case TableKind.Af:
            return "AF"
        case TableKind.Break:
            return "BREAK"
        case TableKind.CompoundRule:
            return "COMPOUNDRULE"
        case TableKind.Iconv:
            return "ICONV"
        case TableKind.Oconv:
            return "OCONV"
        case TableKind.Rep:
            return "REP"
        case TableKind.Map:
            return "MAP"


struct BlockState(Copyable, ImplicitlyCopyable):
    """Explicit parser state for multi-line `.aff` table blocks (Rust enum with payloads, flattened)."""

    var kind: BlockKind
    var is_prefix: Bool
    var flag: Flag
    var cross: Bool
    var remaining: Int
    var tkind: TableKind

    def __init__(out self):
        self.kind = BlockKind.Empty
        self.is_prefix = False
        self.flag = 0
        self.cross = False
        self.remaining = 0
        self.tkind = TableKind.Af

    @staticmethod
    def affix(is_prefix: Bool, flag: Flag, cross: Bool, remaining: Int) -> BlockState:
        var s = BlockState()
        s.kind = BlockKind.Affix
        s.is_prefix = is_prefix
        s.flag = flag
        s.cross = cross
        s.remaining = remaining
        return s

    @staticmethod
    def table(kind: TableKind, remaining: Int) -> BlockState:
        var s = BlockState()
        s.kind = BlockKind.Table
        s.tkind = kind
        s.remaining = remaining
        return s


struct AffBuilder(Movable):
    var flag_mode: FlagMode
    var flag_aliases: List[Int]
    var ignore_chars: List[UInt32]
    var try_chars: Buf
    var key_layout: Buf
    var wordchars: Buf
    var special: SpecialFlags
    var compound_min: Int
    var compound_rules: CompoundRuleTable
    var max_ngram_sugs: Int
    var max_diff: Int
    var only_max_diff: Bool
    var no_split_sugs: Bool
    var fullstrip: Bool
    var has_pfx_cont: Bool
    var has_sfx_cont: Bool
    var has_break: Bool
    var breaks: List[BreakRule]
    var iconv: List[ConvRule]
    var oconv: List[ConvRule]
    var rep: List[RepRule]
    var map_groups: List[List[Buf]]
    var strings: Buf
    var conditions: ConditionPool
    var prefixes: List[AffixRule]
    var suffixes: List[AffixRule]
    var flag_buf: List[Flag]

    def __init__(out self, flag_mode: FlagMode):
        self.flag_mode = flag_mode
        self.flag_aliases = List[Int]()
        self.ignore_chars = List[UInt32]()
        self.try_chars = Buf()
        self.key_layout = Buf()
        self.wordchars = Buf()
        self.special = SpecialFlags()
        self.compound_min = DEFAULT_COMPOUND_MIN
        self.compound_rules = CompoundRuleTable()
        self.max_ngram_sugs = DEFAULT_MAX_NGRAM_SUGS
        self.max_diff = DEFAULT_MAX_DIFF
        self.only_max_diff = False
        self.no_split_sugs = False
        self.fullstrip = False
        self.has_pfx_cont = False
        self.has_sfx_cont = False
        self.has_break = False
        self.breaks = List[BreakRule]()
        self.iconv = List[ConvRule]()
        self.oconv = List[ConvRule]()
        self.rep = List[RepRule]()
        self.map_groups = List[List[Buf]]()
        self.strings = Buf()
        self.conditions = ConditionPool()
        self.prefixes = List[AffixRule]()
        self.suffixes = List[AffixRule]()
        self.flag_buf = List[Flag]()

    def push_str(mut self, s: SV) raises HunspellError -> Tuple[Int, Int]:
        if s.n == 0:
            return (0, 0)
        if s.n > 65535:
            raise HunspellError(HunspellErrorKind.WordTooLong)
        if self.strings.len() + s.n > MAX_ARENA_BYTES:
            raise HunspellError(HunspellErrorKind.LimitExceeded)
        var off = self.strings.len()
        self.strings.push_sv(s)
        return (off, s.n)

    def single_flag(mut self, token: Optional[SV], line: Int) raises HunspellError -> Flag:
        if not token:
            raise HunspellError(HunspellErrorKind.InvalidDirective, line)
        return decode_single_flag(self.flag_mode, token.value(), line, self.flag_buf)



def finish_aff(var self_: AffBuilder) raises HunspellError -> AffixData:
    if not self_.has_break:
        push_default_breaks(self_.breaks)
    if len(self_.ignore_chars) > 0:
        strip_affix_ignores(self_.prefixes, self_.strings, self_.ignore_chars)
        strip_affix_ignores(self_.suffixes, self_.strings, self_.ignore_chars)
        self_.conditions.strip_ignores(self_.prefixes, self_.ignore_chars)
        self_.conditions.strip_ignores(self_.suffixes, self_.ignore_chars)
    self_.conditions.shrink_to_fit()
    var d = AffixData()
    d.flag_mode = self_.flag_mode
    d.special = self_.special
    d.compound_min = self_.compound_min
    d.max_ngram_sugs = self_.max_ngram_sugs
    d.max_diff = self_.max_diff
    d.only_max_diff = self_.only_max_diff
    d.no_split_sugs = self_.no_split_sugs
    d.fullstrip = self_.fullstrip
    d.has_pfx_cont = self_.has_pfx_cont
    d.has_sfx_cont = self_.has_sfx_cont
    d.key_neighbors = KeyTable.from_layout(self_.key_layout.view())
    d.prefixes = AffixTable.build(self_.prefixes.copy(), self_.strings.view(), True)
    d.suffixes = AffixTable.build(self_.suffixes.copy(), self_.strings.view(), False)
    swap(d.flag_aliases, self_.flag_aliases)
    swap(d.ignore_chars, self_.ignore_chars)
    swap(d.try_chars, self_.try_chars)
    swap(d.wordchars, self_.wordchars)
    swap(d.compound_rules, self_.compound_rules)
    swap(d.breaks, self_.breaks)
    d.iconv = ConvTable.from_rules(_take_conv(self_.iconv))
    d.oconv = ConvTable.from_rules(_take_conv(self_.oconv))
    var rep = List[RepRule]()
    swap(rep, self_.rep)
    d.rep = RepTable.from_rules(rep^)
    var groups = List[List[Buf]]()
    swap(groups, self_.map_groups)
    d.map_groups = MapTable.from_groups(groups^)
    swap(d.strings, self_.strings)
    swap(d.conditions, self_.conditions)
    return d^


def _take_conv(mut src: List[ConvRule]) -> List[ConvRule]:
    var out = List[ConvRule]()
    swap(out, src)
    return out^


def parse_aff(aff_in: SV, mut pool: FlagSetPool, mut flag_index: Dict[String, Int]) raises HunspellError -> AffixData:
    """Parses a UTF-8 Hunspell `.aff` document, interning affix continuation flags into `pool`."""
    var aff = aff_in
    if aff.n >= 3 and aff.at(0) == 0xEF and aff.at(1) == 0xBB and aff.at(2) == 0xBF:
        aff = aff.from_(3)
    var flag_mode = scan_flag_mode(aff)
    var b = AffBuilder(flag_mode)
    var state = BlockState()
    var lines = Lines(aff)
    var zero_idx = 0
    while True:
        var raw_opt = lines.next()
        if not raw_opt:
            break
        var raw_line = raw_opt.value()
        var line = zero_idx + 1
        zero_idx += 1
        var trimmed = raw_line.trim_ascii()
        if trimmed.n == 0 or trimmed.at(0) == 35:
            continue
        var parts = Words(trimmed)
        var kw_opt = parts.next()
        if not kw_opt:
            continue
        var kw = kw_opt.value()
        var consumed = try_consume_block(state, kw, parts.copy(), line, b, pool, flag_index)
        if consumed:
            state = consumed.value()
            continue
        state = parse_directive(kw, parts, line, b)
    return finish_aff(b^)


def scan_flag_mode(aff: SV) raises HunspellError -> FlagMode:
    var mode = FlagMode.Short
    var lines = Lines(aff)
    var zero_idx = 0
    while True:
        var raw_opt = lines.next()
        if not raw_opt:
            break
        var line = zero_idx + 1
        zero_idx += 1
        var trimmed = raw_opt.value().trim_ascii()
        if trimmed.n == 0 or trimmed.at(0) == 35:
            continue
        var parts = Words(trimmed)
        var first = parts.next()
        if first and sv_is(first.value(), "FLAG"):
            var tok = parts.next()
            if not tok:
                raise HunspellError(HunspellErrorKind.InvalidFlagMode, line)
            mode = flag_mode_parse(tok.value(), line)
    return mode


def _step_affix(is_prefix: Bool, flag: Flag, cross: Bool, remaining: Int) -> BlockState:
    if remaining <= 1:
        return BlockState()
    return BlockState.affix(is_prefix, flag, cross, remaining - 1)


def _step_table(kind: TableKind, remaining: Int) -> BlockState:
    if remaining <= 1:
        return BlockState()
    return BlockState.table(kind, remaining - 1)


def try_consume_block(
    state: BlockState,
    kw: SV,
    var parts: Words,
    line: Int,
    mut b: AffBuilder,
    mut pool: FlagSetPool,
    mut flag_index: Dict[String, Int],
) raises HunspellError -> Optional[BlockState]:
    if state.kind == BlockKind.Empty:
        return None
    if state.kind == BlockKind.Affix:
        var expected: StaticString = "PFX" if state.is_prefix else "SFX"
        if not sv_is(kw, expected):
            return None
        var tok_flag = parts.next()
        if not tok_flag:
            raise HunspellError(HunspellErrorKind.InvalidDirective, line)
        var entry_flag = decode_single_flag(b.flag_mode, tok_flag.value(), line, b.flag_buf)
        if entry_flag != state.flag:
            return None
        var peek = parts.copy()
        var p1 = peek.next()
        if p1 and (sv_is(p1.value(), "Y") or sv_is(p1.value(), "y") or sv_is(p1.value(), "N") or sv_is(p1.value(), "n")):
            var p2 = peek.next()
            if p2 and is_ascii_usize(p2.value()):
                var p3 = peek.next()
                if (not p3) or p3.value().at(0) == 35:
                    return None
        parse_affix_entry(state.is_prefix, state.flag, state.cross, parts, line, b, pool, flag_index)
        return _step_affix(state.is_prefix, state.flag, state.cross, state.remaining)
    # Table
    var kind = state.tkind
    if not sv_is(kw, table_keyword(kind)):
        return None
    if kind == TableKind.Iconv or kind == TableKind.Oconv or kind == TableKind.Rep:
        var peek2 = parts.copy()
        var q1 = peek2.next()
        if q1 and is_ascii_usize(q1.value()) and not peek2.next():
            return None
    if kind == TableKind.Af:
        var raw = parts.next()
        if not raw:
            raise HunspellError(HunspellErrorKind.InvalidDirective, line)
        push_flag_alias(b.flag_aliases, b.flag_mode, raw.value(), line, b.flag_buf, pool, flag_index)
    elif kind == TableKind.Break:
        var pat = parts.next()
        if not pat:
            raise HunspellError(HunspellErrorKind.InvalidDirective, line)
        var rule = parse_break_rule(pat.value())
        if rule:
            if len(b.breaks) >= MAX_BREAK_RULES:
                raise HunspellError(HunspellErrorKind.LimitExceeded)
            b.breaks.append(rule.take())
    elif kind == TableKind.CompoundRule:
        var raw2 = parts.next()
        if not raw2:
            raise HunspellError(HunspellErrorKind.InvalidDirective, line)
        push_compound_rule(b, raw2.value(), line)
    elif kind == TableKind.Iconv:
        push_conv(b.iconv, parts, line)
    elif kind == TableKind.Oconv:
        push_conv(b.oconv, parts, line)
    elif kind == TableKind.Rep:
        push_rep(b.rep, parts, line)
    else:
        var raw3 = parts.next()
        if not raw3:
            raise HunspellError(HunspellErrorKind.InvalidDirective, line)
        var group = parse_map_group(raw3.value(), line)
        if len(group) >= 2:
            if len(b.map_groups) >= MAX_MAP_GROUPS:
                raise HunspellError(HunspellErrorKind.LimitExceeded)
            b.map_groups.append(group^)
    return _step_table(kind, state.remaining)


def parse_affix_entry(
    is_prefix: Bool,
    flag: Flag,
    cross: Bool,
    mut parts: Words,
    line: Int,
    mut b: AffBuilder,
    mut pool: FlagSetPool,
    mut flag_index: Dict[String, Int],
) raises HunspellError:
    var strip_tok_o = parts.next()
    if not strip_tok_o:
        raise HunspellError(HunspellErrorKind.InvalidDirective, line)
    var add_tok_o = parts.next()
    if not add_tok_o:
        raise HunspellError(HunspellErrorKind.InvalidDirective, line)
    var cond_tok_o = parts.next()
    var strip_tok = strip_tok_o.value()
    var add_tok = add_tok_o.value()
    var dot = Buf()
    dot.push_byte(46)
    var cond_tok = dot.view()
    if cond_tok_o:
        cond_tok = cond_tok_o.value()
    var strip = strip_tok
    if strip_tok.n == 1 and strip_tok.at(0) == 48:
        strip = SV.empty()
    var slash = -1
    for i in range(add_tok.n):
        if add_tok.at(i) == 47:
            slash = i
            break
    var add_raw = add_tok
    var has_cont = False
    var cont_raw = SV.empty()
    if slash >= 0:
        add_raw = add_tok.upto(slash)
        cont_raw = add_tok.from_(slash + 1)
        has_cont = True
    var add = add_raw
    if add_raw.n == 1 and add_raw.at(0) == 48:
        add = SV.empty()
    var cont_flags = EMPTY_FLAG_SET
    dot.keep()
    if has_cont:
        cont_flags = resolve_flag_set(b.flag_mode, b.flag_aliases, cont_raw, line, b.flag_buf, pool, flag_index)
    var so = b.push_str(strip)
    var ao = b.push_str(add)
    var cond = b.conditions.parse(cond_tok, line)
    dot.keep()
    var rule = AffixRule(flag, so[0], so[1], ao[0], ao[1], cont_flags, cross, cond)
    if is_prefix:
        if len(b.prefixes) >= MAX_AFFIX_RULES:
            raise HunspellError(HunspellErrorKind.LimitExceeded)
        if cont_flags != EMPTY_FLAG_SET:
            b.has_pfx_cont = True
        b.prefixes.append(rule)
    else:
        if len(b.suffixes) >= MAX_AFFIX_RULES:
            raise HunspellError(HunspellErrorKind.LimitExceeded)
        if cont_flags != EMPTY_FLAG_SET:
            b.has_sfx_cont = True
        b.suffixes.append(rule)


def _start_block_affix(count: Int, is_prefix: Bool, flag: Flag, cross: Bool) -> BlockState:
    if count == 0:
        return BlockState()
    return BlockState.affix(is_prefix, flag, cross, count)


def _start_block_table(count: Int, kind: TableKind) -> BlockState:
    if count == 0:
        return BlockState()
    return BlockState.table(kind, count)


def _try_contains(s: Buf, ch: UInt32) -> Bool:
    var v = s.view()
    var i = 0
    while i < v.n:
        if v.cp_at(i) == ch:
            return True
        i += utf8_len(v.at(i))
    return False


def parse_directive(kw: SV, mut parts: Words, line: Int, mut b: AffBuilder) raises HunspellError -> BlockState:
    if sv_is(kw, "SET") or sv_is(kw, "FLAG"):
        pass
    elif sv_is(kw, "TRY"):
        b.try_chars.clear()
        var raw = parts.next()
        if raw:
            var r = raw.value()
            var i = 0
            while i < r.n:
                var ch = r.cp_at(i)
                if not _try_contains(b.try_chars, ch):
                    b.try_chars.push_cp(ch)
                i += utf8_len(r.at(i))
    elif sv_is(kw, "IGNORE"):
        var t = parts.next()
        b.ignore_chars = parse_ignore_chars(t.value() if t else SV.empty())
    elif sv_is(kw, "KEY"):
        var t2 = parts.next()
        b.key_layout = Buf(t2.value() if t2 else SV.empty())
    elif sv_is(kw, "WORDCHARS"):
        var t3 = parts.next()
        b.wordchars = Buf(t3.value() if t3 else SV.empty())
    elif sv_is(kw, "NOSUGGEST"):
        b.special.nosuggest = Int(b.single_flag(parts.next(), line))
    elif sv_is(kw, "FORBIDDENWORD"):
        b.special.forbidden = Int(b.single_flag(parts.next(), line))
    elif sv_is(kw, "KEEPCASE"):
        b.special.keepcase = Int(b.single_flag(parts.next(), line))
    elif sv_is(kw, "NEEDAFFIX") or sv_is(kw, "PSEUDOROOT"):
        b.special.needaffix = Int(b.single_flag(parts.next(), line))
    elif sv_is(kw, "CIRCUMFIX"):
        b.special.circumfix = Int(b.single_flag(parts.next(), line))
    elif sv_is(kw, "ONLYINCOMPOUND"):
        b.special.onlyincompound = Int(b.single_flag(parts.next(), line))
    elif sv_is(kw, "COMPOUNDFLAG"):
        b.special.compound_flag = Int(b.single_flag(parts.next(), line))
    elif sv_is(kw, "COMPOUNDBEGIN"):
        b.special.compound_begin = Int(b.single_flag(parts.next(), line))
    elif sv_is(kw, "COMPOUNDMIDDLE"):
        b.special.compound_middle = Int(b.single_flag(parts.next(), line))
    elif sv_is(kw, "COMPOUNDEND"):
        b.special.compound_end = Int(b.single_flag(parts.next(), line))
    elif sv_is(kw, "COMPOUNDMIN"):
        b.compound_min = max(parse_usize(parts.next(), line), 1)
    elif sv_is(kw, "MAXNGRAMSUGS"):
        b.max_ngram_sugs = parse_usize(parts.next(), line)
    elif sv_is(kw, "MAXDIFF"):
        b.max_diff = min(parse_usize(parts.next(), line), 10)
    elif sv_is(kw, "ONLYMAXDIFF"):
        b.only_max_diff = True
    elif sv_is(kw, "NOSPLITSUGS"):
        b.no_split_sugs = True
    elif sv_is(kw, "FULLSTRIP"):
        b.fullstrip = True
    elif (
        sv_is(kw, "AF")
        or sv_is(kw, "BREAK")
        or sv_is(kw, "COMPOUNDRULE")
        or sv_is(kw, "ICONV")
        or sv_is(kw, "OCONV")
        or sv_is(kw, "REP")
        or sv_is(kw, "MAP")
    ):
        var kind = TableKind.Map
        if sv_is(kw, "AF"):
            kind = TableKind.Af
        elif sv_is(kw, "BREAK"):
            b.has_break = True
            b.breaks.clear()
            kind = TableKind.Break
        elif sv_is(kw, "COMPOUNDRULE"):
            kind = TableKind.CompoundRule
        elif sv_is(kw, "ICONV"):
            kind = TableKind.Iconv
        elif sv_is(kw, "OCONV"):
            kind = TableKind.Oconv
        elif sv_is(kw, "REP"):
            kind = TableKind.Rep
        var count = parse_usize(parts.next(), line)
        return _start_block_table(count, kind)
    elif sv_is(kw, "PFX") or sv_is(kw, "SFX"):
        var is_prefix = sv_is(kw, "PFX")
        var flag = b.single_flag(parts.next(), line)
        var cr = parts.next()
        var cross: Bool
        if cr and (sv_is(cr.value(), "Y") or sv_is(cr.value(), "y")):
            cross = True
        elif cr and (sv_is(cr.value(), "N") or sv_is(cr.value(), "n")):
            cross = False
        else:
            raise HunspellError(HunspellErrorKind.InvalidDirective, line)
        var count2 = parse_usize(parts.next(), line)
        return _start_block_affix(count2, is_prefix, flag, cross)
    return BlockState()


def is_ascii_usize(tok: SV) -> Bool:
    if tok.n == 0:
        return False
    for i in range(tok.n):
        if not is_ascii_digit(tok.at(i)):
            return False
    return Bool(parse_unsigned(tok, 18446744073709551615))


def parse_usize(token: Optional[SV], line: Int) raises HunspellError -> Int:
    if not token:
        raise HunspellError(HunspellErrorKind.InvalidNumber, line)
    var v = parse_unsigned(token.value(), 18446744073709551615)
    if not v:
        raise HunspellError(HunspellErrorKind.InvalidNumber, line)
    if v.value() > 9223372036854775807:
        return 9223372036854775807
    return Int(v.value())


def push_conv(mut out: List[ConvRule], mut parts: Words, line: Int) raises HunspellError:
    var from_raw = parts.next()
    if not from_raw:
        raise HunspellError(HunspellErrorKind.InvalidDirective, line)
    var to = parts.next()
    if not to:
        raise HunspellError(HunspellErrorKind.InvalidDirective, line)
    var f = from_raw.value()
    var anchor_end = False
    if f.n > 0 and f.at(f.n - 1) == 95:
        f = f.upto(f.n - 1)
        anchor_end = True
    if f.n > 0:
        if len(out) >= MAX_CONV_RULES:
            raise HunspellError(HunspellErrorKind.LimitExceeded)
        out.append(ConvRule(Buf(f), Buf(to.value()), anchor_end))


def replace_underscore(s: SV) -> Buf:
    var out = Buf()
    for i in range(s.n):
        var c = s.at(i)
        out.push_byte(32 if c == 95 else c)
    return out^


def push_rep(mut out: List[RepRule], mut parts: Words, line: Int) raises HunspellError:
    var from_raw = parts.next()
    if not from_raw:
        raise HunspellError(HunspellErrorKind.InvalidDirective, line)
    var to_raw = parts.next()
    if not to_raw:
        raise HunspellError(HunspellErrorKind.InvalidDirective, line)
    var rest = from_raw.value()
    var anchor_start = False
    if rest.n > 0 and rest.at(0) == 94:
        anchor_start = True
        rest = rest.from_(1)
    var anchor_end = False
    var core = rest
    if rest.n > 0 and rest.at(rest.n - 1) == 36:
        anchor_end = True
        core = rest.upto(rest.n - 1)
    if core.n > 0:
        if len(out) >= MAX_REP_RULES:
            raise HunspellError(HunspellErrorKind.LimitExceeded)
        out.append(RepRule(replace_underscore(core), replace_underscore(to_raw.value()), anchor_start, anchor_end))


def parse_break_rule(pat: SV) -> Optional[BreakRule]:
    var anchor = BreakAnchor.Anywhere
    var body = pat
    if pat.n > 0 and pat.at(0) == 94:
        var rest = pat.from_(1)
        if rest.n > 0 and rest.at(rest.n - 1) == 36:
            return None
        anchor = BreakAnchor.Start
        body = rest
    elif pat.n > 0 and pat.at(pat.n - 1) == 36:
        anchor = BreakAnchor.End
        body = pat.upto(pat.n - 1)
    if body.n == 0:
        return None
    return BreakRule(anchor, Buf(body))


def _items_contains(items: List[Buf], s: SV) -> Bool:
    for k in range(len(items)):
        if items[k].view().eq(s):
            return True
    return False


def parse_map_group(raw: SV, line: Int) raises HunspellError -> List[Buf]:
    var items = List[Buf]()
    var i = 0
    while i < raw.n:
        var ch_len = utf8_len(raw.at(i))
        if raw.at(i) == 40:
            i += 1
            var start = i
            var closed = False
            while i < raw.n:
                if raw.at(i) == 41:
                    closed = True
                    break
                i += 1
            if not closed:
                raise HunspellError(HunspellErrorKind.InvalidMap, line)
            var inner = raw.sub(start, i)
            i += 1
            if inner.n > 0 and not _items_contains(items, inner):
                items.append(Buf(inner))
        else:
            var s = raw.sub(i, i + ch_len)
            if not _items_contains(items, s):
                items.append(Buf(s))
            i += ch_len
    return items^


def is_compound_meta(ch: UInt32) -> Bool:
    return ch == 40 or ch == 41 or ch == 42 or ch == 63


def push_compound_rule(mut b: AffBuilder, raw: SV, line: Int) raises HunspellError:
    if b.compound_rules.len() >= MAX_COMPOUND_RULES:
        raise HunspellError(HunspellErrorKind.LimitExceeded)
    var start = len(b.compound_rules.atoms)
    var rest = raw
    var count = 0
    while rest.n > 0:
        if count >= MAX_COMPOUND_ATOMS_PER_RULE or len(b.compound_rules.atoms) >= MAX_COMPOUND_RULE_ATOMS:
            raise HunspellError(HunspellErrorKind.LimitExceeded)
        var flag: Flag
        var after_flag: SV
        if rest.at(0) == 40:
            var inner_and_rest = rest.from_(1)
            var close = -1
            for k in range(inner_and_rest.n):
                if inner_and_rest.at(k) == 41:
                    close = k
                    break
            if close < 0:
                raise HunspellError(HunspellErrorKind.InvalidDirective, line)
            flag = decode_raw_single_flag(b.flag_mode, inner_and_rest.upto(close), line, b.flag_buf)
            after_flag = inner_and_rest.from_(close + 1)
        else:
            var first = rest.cp_at(0)
            var first_len = utf8_len(rest.at(0))
            if is_compound_meta(first):
                raise HunspellError(HunspellErrorKind.InvalidDirective, line)
            if b.flag_mode == FlagMode.Short or b.flag_mode == FlagMode.Utf8:
                flag = decode_raw_single_flag(b.flag_mode, rest.upto(first_len), line, b.flag_buf)
                after_flag = rest.from_(first_len)
            elif b.flag_mode == FlagMode.Long:
                if first_len >= rest.n:
                    raise HunspellError(HunspellErrorKind.InvalidFlag, line)
                var second = rest.cp_at(first_len)
                if is_compound_meta(second):
                    raise HunspellError(HunspellErrorKind.InvalidDirective, line)
                var tl = first_len + utf8_len(rest.at(first_len))
                flag = decode_raw_single_flag(b.flag_mode, rest.upto(tl), line, b.flag_buf)
                after_flag = rest.from_(tl)
            else:
                raise HunspellError(HunspellErrorKind.InvalidFlag, line)
        var quant = CompoundQuant.One
        var next_rest = after_flag
        if after_flag.n > 0 and after_flag.at(0) == 42:
            quant = CompoundQuant.ZeroOrMore
            next_rest = after_flag.from_(1)
        elif after_flag.n > 0 and after_flag.at(0) == 63:
            quant = CompoundQuant.ZeroOrOne
            next_rest = after_flag.from_(1)
        b.compound_rules.atoms.append(CompoundAtom(flag, quant))
        count += 1
        rest = next_rest
    if count > 0:
        b.compound_rules.rule_off.append(start)
        b.compound_rules.rule_len.append(count)
