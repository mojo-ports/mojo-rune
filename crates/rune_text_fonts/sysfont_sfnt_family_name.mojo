# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/installed/sfnt.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from rune_font.name import decode_mac_roman
from rune_text_fonts.sysfont_sfnt_name_rank import sfnt_name_record_rank
from rune_text_fonts.sysfont_sfnt_utf16 import decode_sfnt_utf16_be


def _read_u16(data: List[UInt8], pos: Int) -> UInt16:
    return (UInt16(data[pos]) << UInt16(8)) | UInt16(data[pos + 1])


def _clean_name(name: String) -> Optional[String]:
    var cleaned = String("")
    for cp in name.codepoints():
        if UInt32(cp) != UInt32(0):
            cleaned += chr(Int(cp))
    var trimmed = String(cleaned.strip())
    if not trimmed:
        return None
    return Optional[String](trimmed^)


def _decode_name_record(platform: UInt16, encoding: UInt16, raw: List[UInt8]) -> Optional[String]:
    if platform == 3 and (encoding == 1 or encoding == 10):
        return decode_sfnt_utf16_be(raw)
    if platform == 0:
        return decode_sfnt_utf16_be(raw)
    if platform == 1 and encoding == 0:
        var mac_name = decode_mac_roman(raw)
        if not mac_name:
            return None
        return _clean_name(mac_name.value())
    return None


def sfnt_family_name(name_table: List[UInt8]) -> Optional[String]:
    if len(name_table) < 6:
        return None
    var count = Int(_read_u16(name_table, 2))
    var string_offset = Int(_read_u16(name_table, 4))
    if string_offset > len(name_table):
        return None
    var best_rank = UInt8.max
    var best_name = Optional[String]()
    for i in range(count):
        var base = 6 + i * 12
        if base + 12 > len(name_table):
            break
        var platform = _read_u16(name_table, base)
        var encoding = _read_u16(name_table, base + 2)
        var language = _read_u16(name_table, base + 4)
        var name_id = _read_u16(name_table, base + 6)
        var raw_len = Int(_read_u16(name_table, base + 8))
        var raw_offset = Int(_read_u16(name_table, base + 10))
        var rank = sfnt_name_record_rank(platform, encoding, language, name_id)
        if not rank:
            continue
        var storage_pos = string_offset + raw_offset
        if storage_pos < string_offset or storage_pos + raw_len > len(name_table):
            continue
        var raw = List[UInt8](capacity=raw_len)
        for pos in range(storage_pos, storage_pos + raw_len):
            raw.append(name_table[pos])
        var decoded = _decode_name_record(platform, encoding, raw)
        if not decoded:
            continue
        if rank.value() < best_rank:
            best_rank = rank.value()
            best_name = decoded.take()
            if best_rank == 0:
                break
    return best_name^
