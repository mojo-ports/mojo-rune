# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-log/src/lib.rs (and macros.rs)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The logger: a runtime max level, one installed sink, and the record path the macros used.

Mojo 1.3 has no `&'static dyn Log` and no global variables, so the global logger is a `Logger`
value the program owns. The sink is a fixed set: `Nop` (the default, drops everything),
`Capture` (keeps records in the logger, for tests), or `Callback` (a noncapturing `thin` function
pointer, the step 23 pattern). There are no `log!`-style macros: callers pass the target,
module path, file and line, and skip formatting when `enabled` is false.
"""

from rune_log.level import Level, LevelFilter, STATIC_MAX_LEVEL
from rune_log.record import Metadata, Record

comptime SET_LOGGER_ERROR = "attempted to set a logger after the logging system was already initialized"
comptime LogFn = def(Record) thin -> None


enum SinkKind(Copyable, ImplicitlyCopyable):
    case Nop
    case Capture
    case Callback


def static_enabled(level: Level) -> Bool:
    """True if `level` passes the compile-time `STATIC_MAX_LEVEL` cap."""
    return level.rank() <= STATIC_MAX_LEVEL.rank()


struct Logger(Movable):
    var max_level: LevelFilter
    var kind: SinkKind
    var installed: Bool
    var callback: Optional[LogFn]
    var blocked_target: Optional[String]
    var captured: List[Record]
    var flushes: Int

    def __init__(out self):
        self.max_level = LevelFilter.Off
        self.kind = SinkKind.Nop
        self.installed = False
        self.callback = None
        self.blocked_target = None
        self.captured = List[Record]()
        self.flushes = 0

    def set_max_level(mut self, level: LevelFilter):
        self.max_level = level

    def get_max_level(self) -> LevelFilter:
        return self.max_level

    def set_logger_capture(mut self) raises:
        """Installs the capturing sink. Succeeds once; later calls raise, as `set_logger` does."""
        if self.installed:
            raise Error(SET_LOGGER_ERROR)
        self.installed = True
        self.kind = SinkKind.Capture

    def set_logger_callback(mut self, f: LogFn) raises:
        if self.installed:
            raise Error(SET_LOGGER_ERROR)
        self.installed = True
        self.kind = SinkKind.Callback
        self.callback = f

    def block_target(mut self, target: Optional[String]):
        """Capture sink only: records for this target are reported as not enabled."""
        self.blocked_target = target.copy()

    def sink_enabled(self, target: String) -> Bool:
        if self.kind == SinkKind.Nop:
            return False
        if self.kind == SinkKind.Capture:
            if self.blocked_target:
                return self.blocked_target.value() != target
            return True
        return True

    def enabled(self, level: Level, target: String) -> Bool:
        """Static cap, runtime max level, then the sink's own `enabled` (macro gate plus logger)."""
        return static_enabled(level) and level.rank() <= self.max_level.rank() and self.sink_enabled(target)

    def log(
        mut self,
        level: Level,
        target: String,
        args: String,
        module_path: String,
        file: String,
        line: Int,
    ):
        if not self.enabled(level, target):
            return
        var record = Record(
            Metadata(level, target.copy()),
            args.copy(),
            Optional(module_path.copy()),
            True,
            Optional(file.copy()),
            True,
            Optional(line),
        )
        if self.kind == SinkKind.Capture:
            self.captured.append(record^)
        elif self.kind == SinkKind.Callback:
            self.callback.value()(record)

    def flush(mut self):
        self.flushes += 1

    def take_captured(mut self) -> List[Record]:
        var out = self.captured.copy()
        self.captured = List[Record]()
        return out^
