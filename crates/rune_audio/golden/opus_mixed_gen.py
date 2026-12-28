#!/usr/bin/env python3
# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio golden fixtures
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Generates Ogg Opus golden fixtures that cross Opus modes inside one logical stream.

Each source is encoded by ffmpeg/libopus in one mode (SILK with `voip`, hybrid with `voip` at high
bitrate, CELT with `audio` and `lowdelay`). Their audio packets are then remuxed into one Ogg Opus
stream, so the decoder sees SILK -> CELT -> SILK -> hybrid transitions (including the redundant
CELT frame on mode switches). Empty (0-byte) packets exercise the PLC path, and 1-byte TOC-only
packets exercise the DTX/PLC path.

Usage: python3 -I crates/rune_audio/golden/opus_mixed_gen.py <out_dir>
Requires ffmpeg on PATH (or FFMPEG=/path/to/ffmpeg).
"""

import os
import subprocess
import sys
import tempfile

FFMPEG = os.environ.get("FFMPEG", "ffmpeg")


def ogg_crc32(data):
    crc = 0
    for b in data:
        crc ^= b << 24
        for _ in range(8):
            crc = ((crc << 1) ^ 0x04C11DB7) & 0xFFFFFFFF if crc & 0x80000000 else (crc << 1) & 0xFFFFFFFF
    return crc


def read_ogg_packets(path):
    """Returns every logical packet of a single-stream Ogg file as bytes (no reassembly edge cases)."""
    data = open(path, "rb").read()
    pos = 0
    packets = []
    cur = b""
    while pos + 27 <= len(data):
        assert data[pos:pos + 4] == b"OggS", "not an Ogg page"
        nseg = data[pos + 26]
        segs = data[pos + 27:pos + 27 + nseg]
        body_start = pos + 27 + nseg
        off = body_start
        for lace in segs:
            cur += data[off:off + lace]
            off += lace
            if lace < 255:
                packets.append(cur)
                cur = b""
        pos = off
    return packets


def opus_frame_samples(packet):
    """Decoded samples per channel for one Opus packet (48 kHz), from the TOC byte and frame count."""
    if len(packet) == 0:
        return 960
    toc = packet[0]
    config = toc >> 3
    if config < 12:
        size = [480, 960, 1920, 2880][config & 3]
    elif config < 16:
        size = [480, 960][config & 1]
    else:
        size = [120, 240, 480, 960][config & 3]
    code = toc & 3
    frames = 1 if code == 0 else (2 if code in (1, 2) else packet[1] & 0x3F)
    return size * frames


def toc_config(packet):
    return (packet[0] >> 3) if packet else -1


def ogg_page(header_type, granule, serial, seq, packets):
    segs = []
    body = b""
    for p in packets:
        n = len(p)
        while n >= 255:
            segs.append(255)
            n -= 255
        segs.append(n)
        body += p
    hdr = bytearray(b"OggS" + bytes([0, header_type]))
    hdr += granule.to_bytes(8, "little", signed=False)
    hdr += serial.to_bytes(4, "little")
    hdr += seq.to_bytes(4, "little")
    hdr += b"\x00\x00\x00\x00"
    hdr += bytes([len(segs)])
    page = bytes(hdr) + bytes(segs) + body
    crc = ogg_crc32(page)
    return page[:22] + crc.to_bytes(4, "little") + page[26:]


def write_ogg(path, head, tags, audio, pre_skip, serial=0x5EED, per_page=4):
    pages = []
    seq = 0
    pages.append(ogg_page(0x02, 0, serial, seq, [head]))
    seq += 1
    pages.append(ogg_page(0x00, 0, serial, seq, [tags]))
    seq += 1
    granule = 0
    chunks = [audio[i:i + per_page] for i in range(0, len(audio), per_page)]
    for idx, chunk in enumerate(chunks):
        for p in chunk:
            granule += opus_frame_samples(p)
        last = idx == len(chunks) - 1
        header_type = 0x04 if last else 0x00
        pages.append(ogg_page(header_type, granule + pre_skip, serial, seq, chunk))
        seq += 1
    with open(path, "wb") as f:
        for p in pages:
            f.write(p)


def encode(src, out, args):
    subprocess.run(
        [FFMPEG, "-hide_banner", "-loglevel", "error", "-y", *args, "-c:a", "libopus", out],
        check=True,
    )


def sine_src(out, channels, seconds, kind):
    # Speech-like amplitude-modulated tone (voip path) or pink noise plus tone (CELT/hybrid paths).
    if kind == "speech":
        expr = "sin(2*PI*220*t)*(0.5+0.5*sin(2*PI*3*t))*0.6"
        src = ["-f", "lavfi", "-i", f"aevalsrc={expr}:s=48000:d={seconds}"]
    else:
        src = ["-f", "lavfi", "-i", f"anoisesrc=d={seconds}:c=pink:a=0.25:r=48000"]
    if channels == 2:
        src = src + ["-filter_complex", "[0:a]pan=stereo|c0=c0|c1=0.5*c0[o]", "-map", "[o]"]
    return src


def main():
    out_dir = sys.argv[1]
    os.makedirs(out_dir, exist_ok=True)
    tmp = tempfile.mkdtemp(prefix="opusgen")

    def gen(name, channels, args):
        path = os.path.join(tmp, name + ".ogg")
        cmd = args + ["-ac", str(channels), "-ar", "48000"]
        encode(name, path, cmd)
        return read_ogg_packets(path)

    # Source streams: SILK (voip), hybrid (voip, high rate, fullband), CELT (audio, lowdelay).
    silk_m = gen("silk_m", 1, sine_src("", 1, 2, "speech") + ["-b:a", "16k", "-application", "voip", "-frame_duration", "20", "-cutoff", "8000"])
    hyb_m = gen("hyb_m", 1, sine_src("", 1, 2, "noise") + ["-b:a", "48k", "-application", "voip", "-frame_duration", "20", "-cutoff", "20000"])
    celt_m = gen("celt_m", 1, sine_src("", 1, 2, "noise") + ["-b:a", "64k", "-application", "audio", "-frame_duration", "20"])
    low_m = gen("low_m", 1, sine_src("", 1, 2, "noise") + ["-b:a", "48k", "-application", "lowdelay", "-frame_duration", "10"])
    silk_s = gen("silk_s", 2, sine_src("", 2, 2, "speech") + ["-b:a", "24k", "-application", "voip", "-frame_duration", "20", "-cutoff", "8000"])
    low_s = gen("low_s", 2, sine_src("", 2, 2, "noise") + ["-b:a", "64k", "-application", "lowdelay", "-frame_duration", "20"])

    def head_tags(name, channels):
        path = os.path.join(tmp, name + ".ogg")
        pk = read_ogg_packets(path)
        return pk[0], pk[1]

    head_m, tags_m = head_tags("silk_m", 1)
    head_s, tags_s = head_tags("silk_s", 2)
    pre_skip = int.from_bytes(head_m[10:12], "little")
    pre_skip_s = int.from_bytes(head_s[10:12], "little")

    def dropped(n):
        return [b""] * n

    def dtx(config):
        return [bytes([config << 3])]

    mixed_m = (
        silk_m[2:42]
        + dropped(3)
        + hyb_m[2:42]
        + dtx(silk_m[2][0] >> 3)
        + dtx(silk_m[2][0] >> 3)
        + celt_m[2:42]
        + low_m[2:62]
        + silk_m[42:82]
        + dropped(2)
        + hyb_m[42:82]
    )
    mixed_s = silk_s[2:42] + dropped(2) + low_s[2:42] + silk_s[42:70]
    write_ogg(os.path.join(out_dir, "opus_mode_mix_mono.ogg"), head_m, tags_m, mixed_m, pre_skip)
    write_ogg(os.path.join(out_dir, "opus_mode_mix_stereo.ogg"), head_s, tags_s, mixed_s, pre_skip_s)

    # Mode histogram per file so coverage claims can be checked.
    for name, seq in [("mono", mixed_m), ("stereo", mixed_s)]:
        configs = [toc_config(p) for p in seq if p]
        silk = sum(1 for c in configs if 0 <= c < 12)
        hyb = sum(1 for c in configs if 12 <= c < 16)
        celt = sum(1 for c in configs if c >= 16)
        empty = sum(1 for p in seq if len(p) == 0)
        short = sum(1 for p in seq if len(p) == 1)
        print(f"{name}: packets={len(seq)} silk={silk} hybrid={hyb} celt={celt} empty={empty} toc_only={short}")


if __name__ == "__main__":
    main()
