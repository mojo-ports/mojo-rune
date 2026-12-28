# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same lines as golden/mp4_boxes/rust (`info`, `sample`, `end`, rgbw and truncation errors).

Usage (from the repository root):
    pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
        crates/rune_audio/golden/mp4_boxes/mp4_boxes_golden.mojo
"""

from std.pathlib import Path

from rune_audio.mp4.boxes import CODEC_AAC, CODEC_ALAC, CODEC_FLAC, CODEC_OPUS, CODEC_OTHER, fcc
from rune_audio.mp4.mod import new_mp4_reader, probe_mp4

comptime SILENCE_PATH: String = "upstream/src/crates/rune/tests/fixtures/silence.m4a"
comptime RGBW_PATH: String = "upstream/src/crates/rune/tests/fixtures/rgbw.mp4"


def hex8(v: Int) -> String:
    var digits = "0123456789abcdef"
    var out = String()
    var i = 7
    while i >= 0:
        var nib = (v >> (i * 4)) & 0xF
        out += digits[byte=nib]
        i -= 1
    return out


def prefix(d: List[UInt8], n: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(n):
        out.append(d[i])
    return out^


def err_of_reader(file: List[UInt8]) -> String:
    try:
        _ = new_mp4_reader(file)
    except e:
        return String(e)
    return String("ok")


def main() raises:
    var f = Path(SILENCE_PATH).read_bytes()
    var info = probe_mp4(f)
    var codec = String("")
    var payload_len = len(info.codec.payload)
    if info.codec.kind == CODEC_AAC:
        codec = String("Aac")
    elif info.codec.kind == CODEC_OPUS:
        codec = String("Opus")
    elif info.codec.kind == CODEC_FLAC:
        codec = String("Flac")
    elif info.codec.kind == CODEC_ALAC:
        codec = String("Alac")
    elif info.codec.kind == CODEC_OTHER:
        codec = String("Other ") + hex8(info.codec.other)
        payload_len = 0
    var total = String("none")
    if info.trim.total_set:
        total = String(info.trim.total_samples)
    var elst = String("none")
    if info.trim.elst_set:
        elst = String(info.trim.elst_media_time) + "/" + String(info.trim.elst_segment_duration)
    print(
        "info major=" + hex8(info.major_brand)
        + " mvts=" + String(info.movie_timescale)
        + " mvdur=" + String(info.movie_duration)
        + " mts=" + String(info.media_timescale)
        + " mdur=" + String(info.media_duration)
        + " codec=" + codec
        + " len=" + String(payload_len)
        + " sr=" + String(info.sample_rate)
        + " ch=" + String(info.channels)
        + " bits=" + String(info.sample_size)
        + " n=" + String(info.sample_count)
        + " delay=" + String(info.trim.encoder_delay)
        + " pad=" + String(info.trim.encoder_padding)
        + " total=" + total
        + " elst=" + elst
    )

    var r = new_mp4_reader(f)
    var i = 0
    while True:
        var s = r.next_sample(f)
        if not s.has:
            break
        print(
            "sample i=" + String(i) + " lo=" + String(s.lo) + " hi=" + String(s.hi)
            + " dur=" + String(s.duration) + " pts=" + String(s.pts)
        )
        i += 1
    print("end samples=" + String(i))

    var rgbw = Path(RGBW_PATH).read_bytes()
    var probe_line = String("rgbw probe_ok")
    try:
        _ = probe_mp4(rgbw)
    except e:
        probe_line = "rgbw probe_err " + String(e)
    print(probe_line)
    print("rgbw reader_" + ("ok" if err_of_reader(rgbw) == "ok" else "err " + err_of_reader(rgbw)))

    var cuts = List[Int]()
    cuts.append(1)
    cuts.append(7)
    cuts.append(15)
    cuts.append(27)
    cuts.append(35)
    cuts.append(143)
    cuts.append(432)
    cuts.append(710)
    cuts.append(881)
    cuts.append(889)
    cuts.append(897)
    cuts.append(950)
    cuts.append(1004)
    for cut in cuts:
        var e = err_of_reader(prefix(f, cut))
        if e == "ok":
            print("cut=" + String(cut) + " ok")
        else:
            print("cut=" + String(cut) + " err " + e)

    var r890 = new_mp4_reader(prefix(f, 890))
    var first = String("first_next_ok")
    try:
        _ = r890.next_sample(prefix(f, 890))
    except e:
        first = "first_next_err " + String(e)
    print("cut=890 " + first)
    var second = r890.next_sample(prefix(f, 890))
    if second.has:
        print("cut=890 second_next_some")
    else:
        print("cut=890 second_next_none")
