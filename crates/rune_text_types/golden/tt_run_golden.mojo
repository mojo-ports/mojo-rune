# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/spec.rs and hash.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.memory import bitcast
from rune_core.tok import Family, OpticalSize, TextStyle
from rune_text_types.tt_run import Run
from rune_text_types.tt_run_hash import KeyHasher


def _next(mut state: UInt32) -> UInt32:
    state = state * 1664525 + 1013904223
    return state


def _float(mut state: UInt32) -> Float32:
    return bitcast[DType.float32](_next(state))


def main():
    var state = UInt32(44)
    var chunks: List[String] = ["a", "é", "आ", "😺", "\x00", " ", "ß", "👩‍💻"]
    for i in range(4096):
        var text = String()
        for _ in range(i % 193):
            var pick = _next(state) >> 16
            if i < 193:
                text += chr(Int(pick % 95) + 32)
            else:
                text += chunks[Int(pick % UInt32(len(chunks)))]
        var style = TextStyle(_float(state), _float(state))
        style.line_height = _float(state)
        style.tracking = _float(state)
        var scale = _float(state)
        var opsz = _float(state)
        if i % 4 == 1:
            style.family = Family.Mono()
        elif i % 4 == 2:
            style.family = Family.SystemMono()
        elif i % 4 == 3:
            style.family = Family.Named(".Apple Color Emoji UI, Noto Séриф")
        if i % 3 == 1:
            style.optical_size = OpticalSize.FontDefault()
        elif i % 3 == 2:
            style.optical_size = OpticalSize.Fixed(opsz)
        if i % 5 == 1:
            style.variations = "'opsz' 14, 'wght' 501"
        if i % 7 == 1:
            style.features = "'tnum' 1, 'ss01' 1"
        style.italic = i % 2 == 1
        var run = Run.new(text.copy())
        var hasher = KeyHasher.from_state(UInt64(i) << 32)
        hasher.write(text.as_bytes())
        print(i, len(run.as_str().as_bytes()), run.hash, run.key(style, scale), hasher.finish())
