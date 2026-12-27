# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/name.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`name` table: record directory, platform ranking, UTF-16BE / MacRoman decoding."""
from rune_font.be import *

comptime NAME_COPYRIGHT: UInt16 = 0
comptime NAME_FAMILY: UInt16 = 1
comptime NAME_SUBFAMILY: UInt16 = 2
comptime NAME_UNIQUE_ID: UInt16 = 3
comptime NAME_FULL_NAME: UInt16 = 4
comptime NAME_VERSION: UInt16 = 5
comptime NAME_POSTSCRIPT_NAME: UInt16 = 6
comptime NAME_TYPO_FAMILY: UInt16 = 16
comptime NAME_TYPO_SUBFAMILY: UInt16 = 17
comptime NAME_WWS_FAMILY: UInt16 = 21
comptime NAME_WWS_SUBFAMILY: UInt16 = 22

comptime PLATFORM_UNICODE: UInt16 = 0
comptime PLATFORM_MACINTOSH: UInt16 = 1
comptime PLATFORM_WINDOWS: UInt16 = 3
comptime WIN_EN_US: UInt16 = 0x0409
comptime WIN_PRIMARY_LANG_MASK: UInt16 = 0x03FF
comptime WIN_PRIMARY_EN: UInt16 = 0x0009
comptime RECORD_LEN = 12

comptime ENC_UTF16BE = 0
comptime ENC_MACROMAN = 1

# Code points for MacRoman bytes 0x80..=0xFF.
def mac_roman_high() -> List[UInt32]:
    var t: List[UInt32] = [
        0x00C4, 0x00C5, 0x00C7, 0x00C9, 0x00D1, 0x00D6, 0x00DC, 0x00E1,
        0x00E0, 0x00E2, 0x00E4, 0x00E3, 0x00E5, 0x00E7, 0x00E9, 0x00E8,
        0x00EA, 0x00EB, 0x00ED, 0x00EC, 0x00EE, 0x00EF, 0x00F1, 0x00F3,
        0x00F2, 0x00F4, 0x00F6, 0x00F5, 0x00FA, 0x00F9, 0x00FB, 0x00FC,
        0x2020, 0x00B0, 0x00A2, 0x00A3, 0x00A7, 0x2022, 0x00B6, 0x00DF,
        0x00AE, 0x00A9, 0x2122, 0x00B4, 0x00A8, 0x2260, 0x00C6, 0x00D8,
        0x221E, 0x00B1, 0x2264, 0x2265, 0x00A5, 0x00B5, 0x2202, 0x2211,
        0x220F, 0x03C0, 0x222B, 0x00AA, 0x00BA, 0x03A9, 0x00E6, 0x00F8,
        0x00BF, 0x00A1, 0x00AC, 0x221A, 0x0192, 0x2248, 0x2206, 0x00AB,
        0x00BB, 0x2026, 0x00A0, 0x00C0, 0x00C3, 0x00D5, 0x0152, 0x0153,
        0x2013, 0x2014, 0x201C, 0x201D, 0x2018, 0x2019, 0x00F7, 0x25CA,
        0x00FF, 0x0178, 0x2044, 0x20AC, 0x2039, 0x203A, 0xFB01, 0xFB02,
        0x2021, 0x00B7, 0x201A, 0x201E, 0x2030, 0x00C2, 0x00CA, 0x00C1,
        0x00CB, 0x00C8, 0x00CD, 0x00CE, 0x00CF, 0x00CC, 0x00D3, 0x00D4,
        0xF8FF, 0x00D2, 0x00DA, 0x00DB, 0x00D9, 0x0131, 0x02C6, 0x02DC,
        0x00AF, 0x02D8, 0x02D9, 0x02DA, 0x00B8, 0x02DD, 0x02DB, 0x02C7,
    ]
    return t^


@fieldwise_init
struct NameRecord(Copyable, ImplicitlyCopyable):
    var platform_id: UInt16
    var encoding_id: UInt16
    var language_id: UInt16
    var name_id: UInt16
    var length: UInt16
    var offset: UInt16


def record_rank(rec: NameRecord) -> Optional[UInt8]:
    if rec.platform_id == PLATFORM_WINDOWS:
        var e = rec.encoding_id
        if e == 10 and rec.language_id == WIN_EN_US:
            return Optional[UInt8](100)
        if e == 1 and rec.language_id == WIN_EN_US:
            return Optional[UInt8](95)
        if (e == 10 or e == 1) and (rec.language_id & WIN_PRIMARY_LANG_MASK) == WIN_PRIMARY_EN:
            return Optional[UInt8](65)
        if e == 10 or e == 1:
            return Optional[UInt8](45)
        if e == 0 and rec.language_id == WIN_EN_US:
            return Optional[UInt8](35)
        if e == 0:
            return Optional[UInt8](25)
        return None
    if rec.platform_id == PLATFORM_UNICODE:
        return Optional[UInt8](UInt8(85) if rec.language_id == 0 else UInt8(75))
    if rec.platform_id == PLATFORM_MACINTOSH and rec.encoding_id == 0:
        return Optional[UInt8](UInt8(70) if rec.language_id == 0 else UInt8(30))
    return None


def record_encoding(rec: NameRecord) -> Optional[Int]:
    if rec.platform_id == PLATFORM_UNICODE:
        return Optional[Int](ENC_UTF16BE)
    if rec.platform_id == PLATFORM_WINDOWS:
        if rec.encoding_id == 0 or rec.encoding_id == 1 or rec.encoding_id == 10:
            return Optional[Int](ENC_UTF16BE)
        return None
    if rec.platform_id == PLATFORM_MACINTOSH and rec.encoding_id == 0:
        return Optional[Int](ENC_MACROMAN)
    return None


def push_cp(mut out: String, cp: UInt32):
    """Pushes a scalar value; invalid scalars become U+FFFD like `char::from_u32(..).unwrap_or`."""
    if cp > 0x10FFFF or (cp >= 0xD800 and cp <= 0xDFFF):
        out += chr(0xFFFD)
    else:
        out += chr(Int(cp))


def decode_utf16_be(raw: List[UInt8]) -> Optional[String]:
    if len(raw) % 2 != 0:
        return None
    var out = String("")
    var i = 0
    var n = len(raw) // 2
    while i < n:
        var c1 = (UInt32(raw[2 * i]) << 8) | UInt32(raw[2 * i + 1])
        i += 1
        if c1 >= 0xD800 and c1 < 0xDC00:
            if i >= n:
                out += chr(0xFFFD)
                continue
            var c2 = (UInt32(raw[2 * i]) << 8) | UInt32(raw[2 * i + 1])
            if c2 < 0xDC00 or c2 > 0xDFFF:
                out += chr(0xFFFD)
                continue
            i += 1
            push_cp(out, ((c1 & 0x3FF) << 10) + (c2 & 0x3FF) + 0x10000)
        else:
            push_cp(out, c1)
    return Optional[String](out^)


def decode_mac_roman(raw: List[UInt8]) -> Optional[String]:
    var table = mac_roman_high()
    var out = String("")
    for i in range(len(raw)):
        var b = raw[i]
        if b < 0x80:
            out += chr(Int(b))
        else:
            out += chr(Int(table[Int(b) - 0x80]))
    return Optional[String](out^)


struct Name(Copyable):
    var version: UInt16
    var count: UInt16
    var data: List[UInt8]
    var storage_offset: Int

    def __init__(out self, var data: List[UInt8]) raises:
        if len(data) < 6:
            raise invalid_table(NAME)
        var version = u16_at(data, 0).value()
        if version != 0 and version != 1:
            raise Error(ERR_UNSUPPORTED)
        var count = u16_at(data, 2).value()
        var storage_offset = Int(u16_at(data, 4).value())
        var records_end = 6 + Int(count) * RECORD_LEN
        if version == 1:
            var ltc = u16_at(data, records_end)
            if not ltc:
                raise invalid_table(NAME)
            var lang_end = records_end + 2 + Int(ltc.value()) * 4
            if lang_end > len(data) or lang_end > storage_offset:
                raise invalid_table(NAME)
        else:
            if records_end > storage_offset:
                raise invalid_table(NAME)
        if records_end > len(data) or storage_offset > len(data):
            raise invalid_table(NAME)
        self.version = version
        self.count = count
        self.storage_offset = storage_offset
        self.data = data^

    def record(self, i: Int) -> Optional[NameRecord]:
        if i < 0 or i >= Int(self.count):
            return None
        var b = 6 + i * RECORD_LEN
        var pid = u16_at(self.data, b)
        var eid = u16_at(self.data, b + 2)
        var lid = u16_at(self.data, b + 4)
        var nid = u16_at(self.data, b + 6)
        var length = u16_at(self.data, b + 8)
        var off = u16_at(self.data, b + 10)
        if not pid or not eid or not lid or not nid or not length or not off:
            return None
        return Optional[NameRecord](
            NameRecord(pid.value(), eid.value(), lid.value(), nid.value(), length.value(), off.value())
        )

    def records(self) -> List[NameRecord]:
        var out = List[NameRecord]()
        for i in range(Int(self.count)):
            var r = self.record(i)
            if not r:
                break
            out.append(r.value())
        return out^

    def _raw(self, rec: NameRecord, enc: Int) -> Optional[List[UInt8]]:
        var start = self.storage_offset + Int(rec.offset)
        if Int(rec.offset) + Int(rec.length) > len(self.data) - self.storage_offset:
            return None
        var raw = slice_at(self.data, start, Int(rec.length))
        if not raw:
            return None
        if enc == ENC_UTF16BE and len(raw.value()) % 2 != 0:
            return None
        return raw^

    def decode_record(self, rec: NameRecord) -> Optional[String]:
        var enc = record_encoding(rec)
        if not enc:
            return None
        var raw = self._raw(rec, enc.value())
        if not raw:
            return None
        if enc.value() == ENC_UTF16BE:
            return decode_utf16_be(raw.value())
        return decode_mac_roman(raw.value())

    def get(self, id: UInt16) -> Optional[String]:
        var best_rank: Int = -1
        var best = Optional[NameRecord]()
        for rec in self.records():
            if rec.name_id != id:
                continue
            var rank = record_rank(rec)
            if not rank:
                continue
            if best_rank >= 0 and Int(rank.value()) <= best_rank:
                continue
            var enc = record_encoding(rec)
            if not enc:
                continue
            if not self._raw(rec, enc.value()):
                continue
            best_rank = Int(rank.value())
            best = Optional[NameRecord](rec)
            if best_rank == 100:
                break
        if not best:
            return None
        return self.decode_record(best.value())

    def get_by_platform(self, id: UInt16, platform_id: UInt16) -> Optional[String]:
        for rec in self.records():
            if rec.name_id == id and rec.platform_id == platform_id:
                var s = self.decode_record(rec)
                if s:
                    return s^
        return None

    def family_name(self) -> Optional[String]:
        return self.get(NAME_FAMILY)

    def subfamily_name(self) -> Optional[String]:
        return self.get(NAME_SUBFAMILY)

    def full_name(self) -> Optional[String]:
        return self.get(NAME_FULL_NAME)

    def postscript_name(self) -> Optional[String]:
        return self.get(NAME_POSTSCRIPT_NAME)
