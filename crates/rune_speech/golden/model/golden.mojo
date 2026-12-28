# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-speech/src/machine.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mojo side of the golden diff for model.mojo, machine.mojo and lib.mojo.

Drives `Speech[ScriptBackend]` with the same seeded operation sequences as `rust/src/main.rs`,
which drives `Speech::fake(FakeSpeech)`. ScriptBackend mirrors upstream fake.rs `FakeBackend`.
Run: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port crates/rune_speech/golden/model/golden.mojo
"""

from std.math import inf, nan
from rune_speech.lib import Speech
from rune_speech.machine import SpeechBackend
from rune_speech.model import (
    SpeechError,
    SpeechErrorKind,
    SpeechEvent,
    SpeechEventKind,
    SpeechOptions,
    SpeechVoice,
    UtteranceId,
)


struct ScriptBackend(SpeechBackend):
    var available: Bool
    var catalog: List[SpeechVoice]
    var has_active: Bool
    var active_id: UtteranceId
    var spoken: Int
    var stop_count: Int

    def __init__(out self):
        self.available = True
        self.catalog = List[SpeechVoice]()
        self.has_active = False
        self.active_id = UtteranceId(0)
        self.spoken = 0
        self.stop_count = 0

    def is_available(self) -> Bool:
        return self.available

    def voices(self) -> List[SpeechVoice]:
        return self.catalog.copy()

    def refresh_voices(mut self, mut outbox: List[SpeechEvent]):
        outbox.append(SpeechEvent(SpeechEventKind.VoicesChanged, UtteranceId(0)))

    def speak_utterance(
        mut self,
        id: UtteranceId,
        text: String,
        options: SpeechOptions,
        mut outbox: List[SpeechEvent],
    ) -> Optional[SpeechError]:
        if not self.available:
            return SpeechError(SpeechErrorKind.Unavailable, "fake speech unavailable")
        self.spoken += 1
        self.has_active = True
        self.active_id = id
        return None

    def pause(mut self, mut outbox: List[SpeechEvent]) -> Bool:
        if self.has_active:
            outbox.append(SpeechEvent(SpeechEventKind.Paused, self.active_id))
        return True

    def resume(mut self, mut outbox: List[SpeechEvent]) -> Bool:
        if self.has_active:
            outbox.append(SpeechEvent(SpeechEventKind.Resumed, self.active_id))
        return True

    def stop(mut self, mut outbox: List[SpeechEvent]):
        self.has_active = False
        self.stop_count += 1


struct Lcg(Copyable, ImplicitlyCopyable):
    var x: Int

    def __init__(out self, seed: Int):
        self.x = seed

    def next(mut self, n: Int) -> Int:
        self.x = (self.x * 1103515245 + 12345) & 0x7FFFFFFF
        return (self.x >> 8) % n


def _b(x: Bool) -> String:
    if x:
        return "1"
    return "0"


def _tag(kind: SpeechEventKind) -> Int:
    return kind.tag()


def _event_line(e: SpeechEvent) -> String:
    var err_tag = -1
    var err_msg = String("-")
    if e.kind == SpeechEventKind.Failed:
        err_tag = e.error.kind.tag()
        err_msg = e.error.msg
    var s = e.start
    var t = e.end
    if not e.is_boundary():
        s = 0
        t = 0
    return String("e ", _tag(e.kind), " ", e.id.get(), " ", s, " ", t, " ", err_tag, " ", err_msg)


def _texts() -> List[String]:
    var v = List[String]()
    v.append("")
    v.append("   ")
    v.append("hello world. second sentence.")
    v.append("héllo wörld")
    v.append("日本語 テキスト")
    v.append("a")
    v.append("one two three four five six")
    return v^


def main() raises:
    var texts = _texts()
    var cases = 1000
    var ops_per_case = 30
    for c in range(cases):
        var rng = Lcg(c * 7919 + 17)
        var speech = Speech[ScriptBackend](ScriptBackend(), False)
        speech.set_waker()
        var ids = List[UtteranceId]()
        for k in range(ops_per_case):
            var op = rng.next(15)
            var line = String("c ", c, " k ", k, " op ", op)
            if op == 0 or op == 1:
                var text = texts[rng.next(len(texts))]
                var id: UtteranceId
                if op == 0:
                    id = speech.speak(text, SpeechOptions())
                else:
                    id = speech.enqueue(text, SpeechOptions())
                ids.append(id)
                line += String(" r ", id.get())
            elif op == 2:
                speech.pause()
            elif op == 3:
                speech.resume()
            elif op == 4:
                speech.stop()
            elif op == 5:
                if len(ids) > 0:
                    var ok = speech.cancel(ids[rng.next(len(ids))])
                    line += String(" r ", _b(ok))
                else:
                    line += " r -"
            elif op == 6:
                line += String(" r ", _b(_emit_started(speech)))
            elif op == 7 or op == 8:
                var n = 11
                var s = rng.next(n + 4)
                var t = rng.next(n + 4)
                line += String(" r ", _b(_emit_range(speech, op == 8, s, t)))
            elif op == 9:
                line += String(" r ", _b(_finish(speech)))
            elif op == 10:
                line += String(" r ", _b(_fail(speech, rng.next(4))))
            elif op == 11:
                speech.engine.backend.available = rng.next(2) == 0
            elif op == 12:
                var nv = rng.next(3)
                speech.engine.backend.catalog = List[SpeechVoice]()
                for v in range(nv):
                    speech.engine.backend.catalog.append(
                        SpeechVoice(String("v", v), String("Voice ", v), "en-US")
                    )
                speech.deliver(SpeechEvent(SpeechEventKind.VoicesChanged, UtteranceId(0)))
            elif op == 13:
                speech.refresh_voices()
            else:
                line += String(" r ", _b(speech.is_available()))
            print(line)
            for e in speech.take_events():
                print(_event_line(e))
            var st = speech.state().tag()
            var act = 0
            var aid = speech.active_utterance()
            if aid:
                act = Int(aid.value().get())
            print(
                String("s ", st, " ", act, " ", speech.queued_count(), " ", speech.wake_count(),
                " ", speech.engine.backend.spoken, " ", speech.engine.backend.stop_count)
            )
            var w = speech.active_word()
            if w:
                var v = w.value()
                print(String("w ", Int(v[0].get()), " ", v[1], " ", v[2]))
            else:
                print("w -")
            var sn = speech.active_sentence()
            if sn:
                var v = sn.value()
                print(String("t ", Int(v[0].get()), " ", v[1], " ", v[2]))
            else:
                print("t -")
        speech.shutdown()
        print(String("end ", c, " ", speech.wake_count()))
    _options_section()


def _fval(mut rng: Lcg) -> Float32:
    var k = rng.next(24)
    if k == 0:
        return nan[DType.float32]()
    if k == 1:
        return inf[DType.float32]()
    if k == 2:
        return -inf[DType.float32]()
    return Float32(rng.next(1 << 20) - (1 << 19)) / Float32(1 << 17)


def _options_section():
    var voices: List[String] = ["", "en-US", "ja-JP"]
    var rng = Lcg(4242)
    for i in range(1000):
        var v = voices[rng.next(3)]
        var l = voices[rng.next(3)]
        var r = _fval(rng)
        var p = _fval(rng)
        var vol = _fval(rng)
        var o = SpeechOptions().with_voice(v).with_language(l).with_rate(r).with_pitch(p).with_volume(vol)
        var vs = "-"
        if o.has_voice:
            vs = o.voice
        var ls = "-"
        if o.has_language:
            ls = o.language
        print(
            String(
                "o ", i, " ", vs, " ", ls, " ", _bits(o.rate), " ", _bits(o.pitch), " ", _bits(o.volume)
            )
        )


def _bits(x: Float32) -> String:
    return String(Int(x.to_bits()))


def _emit_started(mut speech: Speech[ScriptBackend]) -> Bool:
    if not speech.engine.backend.has_active:
        return False
    speech.deliver(SpeechEvent(SpeechEventKind.Started, speech.engine.backend.active_id))
    return True


def _emit_range(mut speech: Speech[ScriptBackend], sentence: Bool, s: Int, t: Int) -> Bool:
    if not speech.engine.backend.has_active:
        return False
    var kind = SpeechEventKind.Word
    if sentence:
        kind = SpeechEventKind.Sentence
    var e = SpeechEvent(kind, speech.engine.backend.active_id)
    e.start = s
    e.end = t
    speech.deliver(e)
    return True


def _finish(mut speech: Speech[ScriptBackend]) -> Bool:
    if not speech.engine.backend.has_active:
        return False
    speech.engine.backend.has_active = False
    speech.deliver(SpeechEvent(SpeechEventKind.Finished, speech.engine.backend.active_id))
    return True


def _fail(mut speech: Speech[ScriptBackend], which: Int) -> Bool:
    if not speech.engine.backend.has_active:
        return False
    speech.engine.backend.has_active = False
    var e = SpeechEvent(SpeechEventKind.Failed, speech.engine.backend.active_id)
    if which == 0:
        e.error = SpeechError(SpeechErrorKind.Unsupported, "")
    elif which == 1:
        e.error = SpeechError(SpeechErrorKind.Unavailable, "x")
    elif which == 2:
        e.error = SpeechError(SpeechErrorKind.InvalidInput, "y")
    else:
        e.error = SpeechError(SpeechErrorKind.Backend, "z")
    speech.deliver(e)
    return True
