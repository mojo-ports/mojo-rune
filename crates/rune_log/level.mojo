# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-log/src/level.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Log levels and level filters. `rank()` gives the Rust derive order (Off < Error < ... < Trace)."""

comptime PARSE_LEVEL_ERROR = "attempted to convert a string that doesn't match an existing log level"


def _ascii_equal(s: String, upper: String) -> Bool:
    var a = s.as_bytes()
    var b = upper.as_bytes()
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        var c = a[i]
        if c >= 97 and c <= 122:
            c -= 32
        if c != b[i]:
            return False
    return True


enum Level(Copyable, ImplicitlyCopyable):
    case Error
    case Warn
    case Info
    case Debug
    case Trace

    def rank(self) -> Int:
        match self:
            case Level.Error:
                return 1
            case Level.Warn:
                return 2
            case Level.Info:
                return 3
            case Level.Debug:
                return 4
            case Level.Trace:
                return 5

    def __eq__(self, other: Level) -> Bool:
        return self.rank() == other.rank()

    def __ne__(self, other: Level) -> Bool:
        return self.rank() != other.rank()

    def __lt__(self, other: Level) -> Bool:
        return self.rank() < other.rank()

    def __le__(self, other: Level) -> Bool:
        return self.rank() <= other.rank()

    def __gt__(self, other: Level) -> Bool:
        return self.rank() > other.rank()

    def __ge__(self, other: Level) -> Bool:
        return self.rank() >= other.rank()

    def as_str(self) -> String:
        match self:
            case Level.Error:
                return "ERROR"
            case Level.Warn:
                return "WARN"
            case Level.Info:
                return "INFO"
            case Level.Debug:
                return "DEBUG"
            case Level.Trace:
                return "TRACE"

    @staticmethod
    def max() -> Level:
        return Level.Trace

    @staticmethod
    def from_str(s: String) raises -> Level:
        if _ascii_equal(s, "ERROR"):
            return Level.Error
        if _ascii_equal(s, "WARN"):
            return Level.Warn
        if _ascii_equal(s, "INFO"):
            return Level.Info
        if _ascii_equal(s, "DEBUG"):
            return Level.Debug
        if _ascii_equal(s, "TRACE"):
            return Level.Trace
        raise Error(PARSE_LEVEL_ERROR)

    def to_level_filter(self) -> LevelFilter:
        match self:
            case Level.Error:
                return LevelFilter.Error
            case Level.Warn:
                return LevelFilter.Warn
            case Level.Info:
                return LevelFilter.Info
            case Level.Debug:
                return LevelFilter.Debug
            case Level.Trace:
                return LevelFilter.Trace


enum LevelFilter(Copyable, ImplicitlyCopyable):
    case Off
    case Error
    case Warn
    case Info
    case Debug
    case Trace

    def rank(self) -> Int:
        match self:
            case LevelFilter.Off:
                return 0
            case LevelFilter.Error:
                return 1
            case LevelFilter.Warn:
                return 2
            case LevelFilter.Info:
                return 3
            case LevelFilter.Debug:
                return 4
            case LevelFilter.Trace:
                return 5

    def __eq__(self, other: LevelFilter) -> Bool:
        return self.rank() == other.rank()

    def __ne__(self, other: LevelFilter) -> Bool:
        return self.rank() != other.rank()

    def __lt__(self, other: LevelFilter) -> Bool:
        return self.rank() < other.rank()

    def __le__(self, other: LevelFilter) -> Bool:
        return self.rank() <= other.rank()

    def __gt__(self, other: LevelFilter) -> Bool:
        return self.rank() > other.rank()

    def __ge__(self, other: LevelFilter) -> Bool:
        return self.rank() >= other.rank()

    def as_str(self) -> String:
        match self:
            case LevelFilter.Off:
                return "OFF"
            case LevelFilter.Error:
                return "ERROR"
            case LevelFilter.Warn:
                return "WARN"
            case LevelFilter.Info:
                return "INFO"
            case LevelFilter.Debug:
                return "DEBUG"
            case LevelFilter.Trace:
                return "TRACE"

    @staticmethod
    def max() -> LevelFilter:
        return LevelFilter.Trace

    @staticmethod
    def from_str(s: String) raises -> LevelFilter:
        if _ascii_equal(s, "OFF"):
            return LevelFilter.Off
        if _ascii_equal(s, "ERROR"):
            return LevelFilter.Error
        if _ascii_equal(s, "WARN"):
            return LevelFilter.Warn
        if _ascii_equal(s, "INFO"):
            return LevelFilter.Info
        if _ascii_equal(s, "DEBUG"):
            return LevelFilter.Debug
        if _ascii_equal(s, "TRACE"):
            return LevelFilter.Trace
        raise Error(PARSE_LEVEL_ERROR)

    def to_level(self) -> Optional[Level]:
        match self:
            case LevelFilter.Off:
                return None
            case LevelFilter.Error:
                return Level.Error
            case LevelFilter.Warn:
                return Level.Warn
            case LevelFilter.Info:
                return Level.Info
            case LevelFilter.Debug:
                return Level.Debug
            case LevelFilter.Trace:
                return Level.Trace


# Compile-time cap. The port has no cargo features, so it is the upstream default (Trace).
comptime STATIC_MAX_LEVEL = LevelFilter.Trace
