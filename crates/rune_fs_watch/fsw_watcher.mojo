# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-fs-watch/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Watcher facade (lib.rs): picks the platform backend, or PollWatcher when requested.

Backend choice: Linux inotify (fsw_linux.mojo) on Linux; macOS FSEvents (fsw_macos.mojo) on macOS,
PollWatcher there when follow_symlinks is set; PollWatcher elsewhere.
Deviation from Rust: events are queued and returned by take_events() instead of a handler callback.
Windows uses ReadDirectoryChangesW (fsw_win32.mojo), compile-checked only.
"""

from std.sys import CompilationTarget
from rune_fs_watch.fsw_event import RecursiveMode, WatchError, WatchEvent
from rune_fs_watch.fsw_linux import LinuxWatcher
from rune_fs_watch.fsw_macos import MacosWatcher
from rune_fs_watch.fsw_poll import DEFAULT_POLL_INTERVAL_MS, PollWatcher
from rune_fs_watch.fsw_win32 import Win32Watcher


struct WatchConfig(Copyable, ImplicitlyCopyable):
    var follow_symlinks: Bool

    def __init__(out self, follow_symlinks: Bool = False):
        self.follow_symlinks = follow_symlinks


struct Watcher(Movable):
    var win32: Optional[Win32Watcher]
    var linux: Optional[LinuxWatcher]
    var macos: Optional[MacosWatcher]
    var poll: Optional[PollWatcher]

    def __init__(out self, config: WatchConfig = WatchConfig()) raises:
        """`Watcher::with_config`."""
        self.win32 = None
        self.linux = None
        self.macos = None
        self.poll = None
        comptime if CompilationTarget.is_linux():
            self.linux = LinuxWatcher(config.follow_symlinks)
        elif CompilationTarget.is_macos():
            if config.follow_symlinks:
                self.poll = PollWatcher(DEFAULT_POLL_INTERVAL_MS, True)
            else:
                self.macos = MacosWatcher()
        else:
            self.win32 = Win32Watcher()

    @staticmethod
    def new_polling(interval_ms: Int) raises -> Self:
        """`Watcher::new_polling`: PollWatcher scanning every interval_ms (clamped to >= 1)."""
        var w = Self(WatchConfig(False))
        w.win32 = None
        w.linux = None
        w.macos = None
        w.poll = PollWatcher(interval_ms, False)
        return w^

    def is_event_driven(self) -> Bool:
        return Bool(self.linux) or Bool(self.macos) or Bool(self.win32)

    def watch(mut self, path: String, mode: RecursiveMode) raises:
        comptime if CompilationTarget.is_linux():
            self.linux.value().watch(path, mode)
        elif not CompilationTarget.is_macos():
            if self.win32:
                self.win32.value().watch(path, mode)
            else:
                self.poll.value().watch(path, mode)
        elif CompilationTarget.is_macos():
            if self.macos:
                self.macos.value().watch(path, mode)
            else:
                self.poll.value().watch(path, mode)
        else:
            self.poll.value().watch(path, mode)

    def unwatch(mut self, path: String) raises:
        comptime if CompilationTarget.is_linux():
            self.linux.value().unwatch(path)
        elif not CompilationTarget.is_macos():
            if self.win32:
                self.win32.value().unwatch(path)
            else:
                self.poll.value().unwatch(path)
        elif CompilationTarget.is_macos():
            if self.macos:
                self.macos.value().unwatch(path)
            else:
                self.poll.value().unwatch(path)
        else:
            self.poll.value().unwatch(path)

    def take_events(mut self) -> List[WatchEvent]:
        comptime if CompilationTarget.is_linux():
            return self.linux.value().take_events()
        elif not CompilationTarget.is_macos():
            if self.win32:
                return self.win32.value().take_events()
            return self.poll.value().take_events()
        elif CompilationTarget.is_macos():
            if self.macos:
                return self.macos.value().take_events()
            return self.poll.value().take_events()
        else:
            return self.poll.value().take_events()

    def close(mut self):
        comptime if CompilationTarget.is_linux():
            self.linux.value().close()
        elif not CompilationTarget.is_macos():
            if self.win32:
                self.win32.value().close()
        elif CompilationTarget.is_macos():
            if self.macos:
                self.macos.value().close()
        if self.poll:
            self.poll.value().close()
