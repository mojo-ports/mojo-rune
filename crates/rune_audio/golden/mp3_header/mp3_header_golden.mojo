# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same lines as the Rust driver in rust/src/main.rs for `parse_frame_header` (step 153.7).

Usage (from the repo root):
  CARGO_TARGET_DIR=<scratch> cargo run --release --quiet \
      --manifest-path crates/rune_audio/golden/mp3_header/rust/Cargo.toml > <scratch>/hdr_rust.txt
  pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
      crates/rune_audio/golden/mp3_header/mp3_header_golden.mojo > <scratch>/hdr_mojo.txt
  diff <scratch>/hdr_rust.txt <scratch>/hdr_mojo.txt
"""

from rune_audio.mp3.header import SYNC_MASK, parse_frame_header
from rune_audio.mp3.types import ChannelKind, MpegVersion


def hex8(u: Int) -> String:
    var h = String("0123456789abcdef")
    var o = String("")
    for k in range(8):
        var shift = 4 * (7 - k)
        o += String(h[byte=(u >> shift) & 0xF])
    return o


def version_name(v: MpegVersion) -> String:
    if v == MpegVersion.Mpeg1:
        return "Mpeg1"
    if v == MpegVersion.Mpeg2:
        return "Mpeg2"
    return "Mpeg2p5"


def mode_name(kind: ChannelKind, ms: Bool, inten: Bool) -> String:
    var m = String("Stereo")
    if kind == ChannelKind.JointStereo:
        m = "JointStereo"
    elif kind == ChannelKind.DualChannel:
        m = "DualChannel"
    elif kind == ChannelKind.Mono:
        m = "Mono"
    if kind != ChannelKind.JointStereo:
        return m + " 0 0"
    return m + " " + String(Int(ms)) + " " + String(Int(inten))


def emit(word: Int) raises:
    var prefix = "w=" + hex8(word)
    try:
        var h = parse_frame_header(word)
        print(
            prefix
            + " ok v=" + version_name(h.version)
            + " br=" + String(h.bitrate)
            + " sr=" + String(h.sample_rate)
            + " sri=" + String(h.sample_rate_idx)
            + " mode=" + mode_name(h.channel_mode.kind, h.channel_mode.mid_side, h.channel_mode.intensity)
            + " crc=" + String(Int(h.has_crc))
            + " len=" + String(h.frame_len)
        )
    except e:
        print(prefix + " err " + String(e))


def main() raises:
    for ver in range(4):
        for layer in range(4):
            for prot in range(2):
                for br in range(16):
                    for sr in range(4):
                        for pad in range(2):
                            for mode in range(4):
                                for ext in range(4):
                                    var word = (
                                        SYNC_MASK
                                        | (ver << 19)
                                        | (layer << 17)
                                        | ((1 - prot) << 16)
                                        | (br << 12)
                                        | (sr << 10)
                                        | (pad << 9)
                                        | (mode << 6)
                                        | (ext << 4)
                                    )
                                    emit(word)
    for i in range(20000):
        var w = ((i * 2654435761) & 0xFFFF_FFFF) ^ ((i * 0x9E3779B9) & 0xFFFF_FFFF)
        emit(w)
        emit(w | SYNC_MASK)
