# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-hunspell/src/error.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Error types and hard parser limits for `rune-hunspell`."""

comptime MAX_ARENA_BYTES = 128 * 1024 * 1024
comptime MAX_DIC_WORDS = 4_000_000
comptime MAX_AFFIX_RULES = 262_144
comptime MAX_CONV_RULES = 16_384
comptime MAX_REP_RULES = 65_536
comptime MAX_MAP_GROUPS = 4_096
comptime MAX_BREAK_RULES = 1_024
comptime MAX_COMPOUND_RULES = 4_096
comptime MAX_COMPOUND_RULE_ATOMS = 65_536
comptime MAX_COMPOUND_ATOMS_PER_RULE = 256
comptime MAX_WORD_BYTES = 4_096
comptime MAX_FLAG_SETS = 65_535
comptime MAX_FLAG_ALIASES = 65_535
comptime MAX_FLAGS_PER_SET = 1_024
comptime MAX_CONDITION_OPS = 256
comptime MAX_CLASS_CHARS = 1_024
comptime MAX_CONDITION_POOL = 1_048_576


enum HunspellErrorKind(Copyable, ImplicitlyCopyable, Equatable):
    case MissingWordCount
    case InvalidWordCount
    case InvalidFlagMode
    case InvalidFlag
    case InvalidDirective
    case InvalidNumber
    case InvalidCondition
    case InvalidMap
    case EmptyWord
    case InvalidWord
    case WordTooLong
    case TooManyFlagSets
    case LimitExceeded


struct HunspellError(Copyable, Equatable, ImplicitlyCopyable, Writable):
    """Error returned when parsing a Hunspell `.aff`/`.dic` pair or adding a word entry.

    Rust has payload variants carrying a one-based `line`; here `line` is 0 for payload-free kinds.
    """

    var kind: HunspellErrorKind
    var line: Int

    def __init__(out self, kind: HunspellErrorKind, line: Int = 0):
        self.kind = kind
        self.line = line

    def __eq__(self, other: Self) -> Bool:
        return self.kind == other.kind and self.line == other.line

    def write_to[W: Writer](self, mut w: W):
        # Debug-style text, e.g. `InvalidCondition { line: 42 }`.
        match self.kind:
            case HunspellErrorKind.MissingWordCount:
                w.write("MissingWordCount")
            case HunspellErrorKind.InvalidWordCount:
                w.write("InvalidWordCount")
            case HunspellErrorKind.InvalidFlagMode:
                w.write("InvalidFlagMode { line: ", self.line, " }")
            case HunspellErrorKind.InvalidFlag:
                w.write("InvalidFlag { line: ", self.line, " }")
            case HunspellErrorKind.InvalidDirective:
                w.write("InvalidDirective { line: ", self.line, " }")
            case HunspellErrorKind.InvalidNumber:
                w.write("InvalidNumber { line: ", self.line, " }")
            case HunspellErrorKind.InvalidCondition:
                w.write("InvalidCondition { line: ", self.line, " }")
            case HunspellErrorKind.InvalidMap:
                w.write("InvalidMap { line: ", self.line, " }")
            case HunspellErrorKind.EmptyWord:
                w.write("EmptyWord")
            case HunspellErrorKind.InvalidWord:
                w.write("InvalidWord")
            case HunspellErrorKind.WordTooLong:
                w.write("WordTooLong")
            case HunspellErrorKind.TooManyFlagSets:
                w.write("TooManyFlagSets")
            case HunspellErrorKind.LimitExceeded:
                w.write("LimitExceeded")

    def display(self) -> String:
        """The Rust `Display` text."""
        match self.kind:
            case HunspellErrorKind.MissingWordCount:
                return "missing word count on first line of .dic"
            case HunspellErrorKind.InvalidWordCount:
                return "invalid word count on first line of .dic"
            case HunspellErrorKind.InvalidFlagMode:
                return String("unsupported FLAG mode in .aff at line ", self.line)
            case HunspellErrorKind.InvalidFlag:
                return String("invalid Hunspell flag at line ", self.line)
            case HunspellErrorKind.InvalidDirective:
                return String("malformed .aff directive at line ", self.line)
            case HunspellErrorKind.InvalidNumber:
                return String("invalid integer in .aff directive at line ", self.line)
            case HunspellErrorKind.InvalidCondition:
                return String("invalid affix condition in .aff at line ", self.line)
            case HunspellErrorKind.InvalidMap:
                return String("invalid MAP entry in .aff at line ", self.line)
            case HunspellErrorKind.EmptyWord:
                return "dictionary word entry must not be empty"
            case HunspellErrorKind.InvalidWord:
                return "dictionary word entry must not contain line breaks"
            case HunspellErrorKind.WordTooLong:
                return "dictionary stem or affix exceeds 65,535 bytes"
            case HunspellErrorKind.TooManyFlagSets:
                return "dictionary exceeds 65,535 distinct flag sets"
            case HunspellErrorKind.LimitExceeded:
                return "dictionary exceeds bounded parser capacity limit"
