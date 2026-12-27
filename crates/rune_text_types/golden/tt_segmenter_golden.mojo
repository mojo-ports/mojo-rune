# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/segmenter.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_text_types.tt_segmenter import (
    non_complex_word_starts,
    word_ends,
    word_starts_for_lengths,
    word_window,
    words,
)
from rune_unicode.utf8 import utf8_len


def _offsets[T: Writable & Copyable](mut line: String, offsets: List[T]):
    line += "|"
    for offset in offsets:
        line += String(offset) + ","


def main():
    var parts: List[String] = [
        "aa",
        ":",
        ".",
        "1",
        "４",
        "'",
        "é",
        " ",
        "   ",
        "́",
        "\u2066",
        "你",
        "👋",
        "\t",
        "\r\n",
        "ภาษาไทย",
        "．",
        "﹕",
        " ",
        "\x0b",
        "foo.bar",
        "Ⅳ",
        "a",
        "🇺🇳",
    ]
    var state = UInt64(441)
    for case_id in range(4096):
        var input = String()
        for _ in range(case_id % 48):
            state = state * 6364136223846793005 + 1
            input += parts[Int((state >> 32) % UInt64(len(parts)))]
        var lengths = List[UInt8]()
        var bytes = input.as_bytes()
        var at = 0
        while at < len(bytes):
            var width = utf8_len(bytes[at])
            lengths.append(UInt8(width))
            at += width

        var result = String(case_id)
        _offsets(result, words(input))
        _offsets(result, word_ends(input))
        _offsets(result, non_complex_word_starts(input, case_id % 300))
        _offsets(result, word_starts_for_lengths(input, lengths))
        var window = word_window(input, (case_id * 13) % (len(bytes) + 4), case_id % 12)
        result += "|" + String(window[0]) + "," + String(window[1])
        print(result)
