# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-speech/src/linux/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Linux speech-dispatcher SSIP backend: `LinuxBackend` over the threaded connection in `conn.mojo`.

Changes from Rust:
- `LinuxBackend` is a handle to a heap `Hub` (see conn.mojo). Rust's `Arc<LinuxBackend>` and the
  `SpeechSink` callbacks become: the engine calls the trait methods on its thread, and events that the
  reader or writer thread produces wait in `Hub.outbox` until `pump` (or the next trait call) drains them.
- The trait methods keep the `outbox` parameter. `is_available` and `voices` have no outbox, so events
  they produce wait for the next drain.
- `pause` and `resume` report whether the command was queued. The daemon's reply is not awaited, as in Rust.
- Spawn fallback: see dial.mojo. Not ported: DNS. `inet_socket:` hosts must be a dotted IPv4 literal,
  an IPv6 literal (no zone id) or `localhost`.
"""

from std.os import getenv
from rune_speech.linux.conn import (
    Cmd,
    CMD_PAUSE,
    CMD_REFRESH,
    CMD_RESUME,
    CMD_SPEAK,
    destroy_hub,
    drain_outbox,
    ensure_connected,
    has_conn,
    new_hub,
    send_cmd,
    shutdown_hub,
    stop_hub,
    voices_copy,
)
from rune_speech.linux.dial import REPLY_TIMEOUT_MS
from rune_speech.linux.ssip import SsipEndpoint, resolve_endpoint
from rune_speech.machine import SpeechBackend
from rune_speech.model import SpeechError, SpeechEvent, SpeechOptions, SpeechVoice, UtteranceId


def _opt(s: String) -> Optional[String]:
    if s.byte_length() == 0:
        return None
    return Optional[String](s)


struct LinuxBackend(SpeechBackend):
    """One SSIP connection to speech-dispatcher, dialled on demand and redialled after a drop."""

    var hub: Int

    def __init__(out self, var endpoint: SsipEndpoint, has_endpoint: Bool, reply_timeout_ms: Int, spawn_allowed: Bool):
        self.hub = new_hub(endpoint^, has_endpoint, reply_timeout_ms, spawn_allowed)

    def __init__(out self, *, deinit move: Self):
        self.hub = move.hub

    def __deinit__(deinit self):
        destroy_hub(self.hub)

    @staticmethod
    def with_endpoint(var endpoint: SsipEndpoint, reply_timeout_ms: Int = REPLY_TIMEOUT_MS) -> LinuxBackend:
        """An explicit endpoint never triggers the spawn fallback (as in Rust's test constructor)."""
        return LinuxBackend(endpoint^, True, reply_timeout_ms, False)

    @staticmethod
    def from_env(reply_timeout_ms: Int = REPLY_TIMEOUT_MS) -> LinuxBackend:
        """`SPEECHD_ADDRESS`, then `$XDG_RUNTIME_DIR` and `$HOME` (see `resolve_endpoint`)."""
        var found = resolve_endpoint(_opt(getenv("SPEECHD_ADDRESS")), _opt(getenv("XDG_RUNTIME_DIR")), _opt(getenv("HOME")))
        if found:
            return LinuxBackend(found.value().copy(), True, reply_timeout_ms, True)
        return LinuxBackend(SsipEndpoint.unix(""), False, reply_timeout_ms, True)

    def has_conn(self) -> Bool:
        """True while a connection sits in the slot (dead or alive). Test hook."""
        return has_conn(self.hub)

    # ---- SpeechBackend ------------------------------------------------------

    def is_available(mut self) -> Bool:
        var err = ensure_connected(self.hub)
        return not err

    def voices(mut self) -> List[SpeechVoice]:
        _ = ensure_connected(self.hub)
        return voices_copy(self.hub)

    def refresh_voices(mut self, mut outbox: List[SpeechEvent]):
        _ = send_cmd(self.hub, Cmd(CMD_REFRESH, 0, String(), SpeechOptions()))
        drain_outbox(self.hub, outbox)

    def speak_utterance(
        mut self,
        id: UtteranceId,
        text: String,
        options: SpeechOptions,
        mut outbox: List[SpeechEvent],
    ) -> Optional[SpeechError]:
        var err = send_cmd(self.hub, Cmd(CMD_SPEAK, id.get(), text, options))
        drain_outbox(self.hub, outbox)
        return err

    def pause(mut self, mut outbox: List[SpeechEvent]) -> Bool:
        var err = send_cmd(self.hub, Cmd(CMD_PAUSE, 0, String(), SpeechOptions()))
        drain_outbox(self.hub, outbox)
        return not err

    def resume(mut self, mut outbox: List[SpeechEvent]) -> Bool:
        var err = send_cmd(self.hub, Cmd(CMD_RESUME, 0, String(), SpeechOptions()))
        drain_outbox(self.hub, outbox)
        return not err

    def stop(mut self, mut outbox: List[SpeechEvent]):
        stop_hub(self.hub)
        drain_outbox(self.hub, outbox)

    def shutdown(mut self, mut outbox: List[SpeechEvent]):
        """CANCEL SELF then QUIT, each acknowledged, so the daemon has seen QUIT before this returns."""
        shutdown_hub(self.hub)
        drain_outbox(self.hub, outbox)

    # ---- event pump ---------------------------------------------------------

    def pump(mut self, mut outbox: List[SpeechEvent]):
        """Delivers daemon events that arrived since the last call. Pass each one to `Speech.deliver`."""
        drain_outbox(self.hub, outbox)
