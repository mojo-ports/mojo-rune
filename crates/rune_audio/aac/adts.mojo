# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/aac/adts.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Audio Data Transport Stream (ADTS) header parser (ISO/IEC 14496-3 1.A.2.2, 13818-7 6.2).

Only `AdtsHeader.parse` is ported so far (what `probe` needs). The frame iterator and the AAC-LC
decoder are not ported. `SAMPLE_RATES` is copied from `aac/codebooks.rs` for the header parser.
Errors are raised as `Error(<Rust Debug text of AacError>)`.
"""


comptime ADTS_HEADER_LEN: Int = 7
comptime ADTS_HEADER_CRC_LEN: Int = 9


def sample_rate_at(idx: Int) -> Int:
    """`SAMPLE_RATES[idx]` from aac/codebooks.rs, or -1 when `idx` is out of range."""
    if idx == 0:
        return 96000
    if idx == 1:
        return 88200
    if idx == 2:
        return 64000
    if idx == 3:
        return 48000
    if idx == 4:
        return 44100
    if idx == 5:
        return 32000
    if idx == 6:
        return 24000
    if idx == 7:
        return 22050
    if idx == 8:
        return 16000
    if idx == 9:
        return 12000
    if idx == 10:
        return 11025
    if idx == 11:
        return 8000
    if idx == 12:
        return 7350
    return -1


@fieldwise_init
struct AdtsHeader(Copyable, ImplicitlyCopyable):
    var mpeg2: Bool
    var has_crc: Bool
    var object_type: Int
    var sample_rate: Int
    var channel_config: Int
    var frame_len: Int
    var header_len: Int
    var buffer_fullness: Int
    var raw_data_blocks: Int

    @staticmethod
    def parse(data: List[UInt8]) raises -> AdtsHeader:
        """Parses an ADTS header starting at byte 0 of `data`."""
        if len(data) < ADTS_HEADER_LEN:
            raise Error("UnexpectedEof")
        if data[0] != 0xFF or (Int(data[1]) & 0xF0) != 0xF0:
            raise Error("InvalidSync")
        var b1 = Int(data[1])
        var b2 = Int(data[2])
        var b3 = Int(data[3])
        var b4 = Int(data[4])
        var b5 = Int(data[5])
        var b6 = Int(data[6])
        var mpeg2 = (b1 & 0x08) != 0
        var layer = (b1 >> 1) & 0x03
        if layer != 0:
            raise Error("InvalidHeader")
        var has_crc = (b1 & 0x01) == 0
        var object_type = ((b2 >> 6) & 0x03) + 1
        var sr_idx = (b2 >> 2) & 0x0F
        var sample_rate = sample_rate_at(sr_idx)
        if sample_rate < 0:
            raise Error("InvalidHeader")
        var channel_config = ((b2 & 0x01) << 2) | ((b3 >> 6) & 0x03)
        var frame_len = ((b3 & 0x03) << 11) | (b4 << 3) | ((b5 >> 5) & 0x07)
        var buffer_fullness = ((b5 & 0x1F) << 6) | ((b6 >> 2) & 0x3F)
        var raw_data_blocks = (b6 & 0x03) + 1

        var header_len: Int
        if has_crc:
            if raw_data_blocks == 1:
                header_len = ADTS_HEADER_CRC_LEN
            else:
                header_len = ADTS_HEADER_LEN + 2 * raw_data_blocks
        else:
            header_len = ADTS_HEADER_LEN
        var trailing_crcs = 0
        if has_crc and raw_data_blocks > 1:
            trailing_crcs = 2 * raw_data_blocks
        if frame_len < header_len + trailing_crcs:
            raise Error("InvalidHeader")
        if len(data) < header_len:
            raise Error("UnexpectedEof")

        return AdtsHeader(
            mpeg2,
            has_crc,
            object_type,
            sample_rate,
            channel_config,
            frame_len,
            header_len,
            buffer_fullness,
            raw_data_blocks,
        )

    def payload_len(self) -> Int:
        return self.frame_len - self.header_len

    def channels(self) -> Int:
        """Decoded channel count, or -1 when `channel_config` is 0 (PCE) or reserved."""
        if self.channel_config >= 1 and self.channel_config <= 6:
            return self.channel_config
        if self.channel_config == 7:
            return 8
        return -1
