# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-speech/src/unsupported.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mojo side of the golden diff for unsupported.mojo.

Drives `UnsupportedBackend` with the same seeded inputs as `rust/src/main.rs`, which includes the
upstream unsupported.rs (pub(crate) upstream) by path and prints the same lines.
Run: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port crates/rune_speech/golden/unsupported/golden.mojo
"""

from rune_speech.machine import SpeechBackend
from rune_speech.model import SpeechError, SpeechErrorKind, SpeechEvent, SpeechOptions, UtteranceId
from rune_speech.unsupported import UnsupportedBackend


struct Lcg(Copyable, ImplicitlyCopyable):
    var x: Int

    def __init__(out self, seed: Int):
        self.x = seed

    def next(mut self, n: Int) -> Int:
        self.x = (self.x * 1103515245 + 12345) & 0x7FFFFFFF
        return (self.x >> 8) % n


def _unsupported_text() -> String:
    return SpeechError(SpeechErrorKind.Unsupported, "").display()


def _res(ok: Bool) -> String:
    if ok:
        return "ok"
    return String("err:", _unsupported_text())


def main() raises:
    var table = List[String]()
    table.append("a")
    table.append("é")
    table.append("日")
    table.append("😀")
    var backend = UnsupportedBackend()
    for c in range(1000):
        var rng = Lcg(c * 7919 + 17)
        var n = rng.next(40)
        var text = String("")
        var chars = 0
        for _ in range(n):
            text += table[rng.next(4)]
            chars += 1
        var id = UtteranceId(UInt64(c + 1))
        var opts = SpeechOptions()
        var outbox = List[SpeechEvent]()
        var speak_err = backend.speak_utterance(id, text, opts, outbox)
        var speak = String("ok")
        if speak_err:
            speak = String("err:", speak_err.value().display())
        var paused = backend.pause(outbox)
        var resumed = backend.resume(outbox)
        var avail = 1 if backend.is_available() else 0
        var line = String(
            c, " avail=", avail, " voices=", len(backend.voices()),
            " bytes=", text.byte_length(), " chars=", chars,
            " speak=", speak, " pause=", _res(paused), " resume=", _res(resumed),
        )
        print(line)
        backend.refresh_voices(outbox)
        backend.stop(outbox)
        backend.shutdown(outbox)
