# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/process.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Background subprocess helpers: a command builder that is safe to spawn from a GUI app.

Upstream `command` pre-sets `CREATE_NO_WINDOW` on Windows so a console child does not flash a window.
This port keeps the flag constant and the builder's recorded state (program, args, env, cwd) for
callers and tests; actually spawning a process is the host's job (Mojo 1.3 has no portable spawn
here). Only the `String` input form of upstream's `AsRef<OsStr>` is ported.
"""

comptime CREATE_NO_WINDOW: UInt32 = 0x0800_0000


struct Command(Copyable, Movable):
    """A recorded command line: program, arguments, environment overrides and working directory."""

    var program: String
    var args: List[String]
    var env_keys: List[String]
    var env_values: List[String]
    var current_dir: Optional[String]

    def __init__(out self, program: String):
        self.program = program
        self.args = List[String]()
        self.env_keys = List[String]()
        self.env_values = List[String]()
        self.current_dir = None

    def arg(mut self, value: String):
        self.args.append(value)

    def args_extend(mut self, values: List[String]):
        for v in values:
            self.args.append(v)

    def env(mut self, key: String, value: String):
        self.env_keys.append(key)
        self.env_values.append(value)

    def set_current_dir(mut self, path: String):
        self.current_dir = path


def command(program: String) -> Command:
    """Builder for `program`. Upstream also applies CREATE_NO_WINDOW on Windows; not applicable on macOS."""
    return Command(program)
