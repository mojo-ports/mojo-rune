# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/metrics.rs (post glyph names)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`post` glyph-name lookup (formats 1.0 and 2.0) over the 258 standard Macintosh PostScript names.

Upstream stores the names front-coded in block-16 tables for speed; this port keeps the verbatim
258-entry oracle (the table upstream's own tests compare the compressed tables against).
"""
from rune_font.be import *

comptime POST_V1: UInt32 = 0x00010000
comptime POST_V2: UInt32 = 0x00020000
comptime DEFAULT_GLYPH_NAME_COUNT: Int = 258



def default_glyph_names() -> List[String]:
    var all = String("")
    all += ".notdef .null nonmarkingreturn space exclam quotedbl numbersign dollar percent ampersand "
    all += "quotesingle parenleft parenright asterisk plus comma hyphen period slash zero one two three "
    all += "four five six seven eight nine colon semicolon less equal greater question at A B C D E F G H I "
    all += "J K L M N O P Q R S T U V W X Y Z bracketleft backslash bracketright asciicircum underscore "
    all += "grave a b c d e f g h i j k l m n o p q r s t u v w x y z braceleft bar braceright asciitilde "
    all += "Adieresis Aring Ccedilla Eacute Ntilde Odieresis Udieresis aacute agrave acircumflex adieresis "
    all += "atilde aring ccedilla eacute egrave ecircumflex edieresis iacute igrave icircumflex idieresis "
    all += "ntilde oacute ograve ocircumflex odieresis otilde uacute ugrave ucircumflex udieresis dagger "
    all += "degree cent sterling section bullet paragraph germandbls registered copyright trademark acute "
    all += "dieresis notequal AE Oslash infinity plusminus lessequal greaterequal yen mu partialdiff "
    all += "summation product pi integral ordfeminine ordmasculine Omega ae oslash questiondown exclamdown "
    all += "logicalnot radical florin approxequal Delta guillemotleft guillemotright ellipsis "
    all += "nonbreakingspace Agrave Atilde Otilde OE oe endash emdash quotedblleft quotedblright quoteleft "
    all += "quoteright divide lozenge ydieresis Ydieresis fraction currency guilsinglleft guilsinglright fi "
    all += "fl daggerdbl periodcentered quotesinglbase quotedblbase perthousand Acircumflex Ecircumflex "
    all += "Aacute Edieresis Egrave Iacute Icircumflex Idieresis Igrave Oacute Ocircumflex apple Ograve "
    all += "Uacute Ucircumflex Ugrave dotlessi circumflex tilde macron breve dotaccent ring cedilla "
    all += "hungarumlaut ogonek caron Lslash lslash Scaron scaron Zcaron zcaron brokenbar Eth eth Yacute "
    all += "yacute Thorn thorn minus multiply onesuperior twosuperior threesuperior onehalf onequarter "
    all += "threequarters franc Gbreve gbreve Idotaccent Scedilla scedilla Cacute cacute Ccaron ccaron "
    all += "dcroat "
    var out = List[String]()
    for s in all.split(" "):
        if s.byte_length() > 0:
            out.append(String(s))
    return out^


def default_glyph_name(idx: Int) -> Optional[String]:
    if idx < 0 or idx >= DEFAULT_GLYPH_NAME_COUNT:
        return None
    return Optional[String](default_glyph_names()[idx])


def lookup_default_glyph_id(needle: List[UInt8]) -> Optional[UInt16]:
    if len(needle) == 0 or len(needle) > 16:
        return None
    var names = default_glyph_names()
    for i in range(len(names)):
        var b = names[i].as_bytes()
        if len(b) != len(needle):
            continue
        var same = True
        for k in range(len(b)):
            if b[k] != needle[k]:
                same = False
                break
        if same:
            return Optional[UInt16](UInt16(i))
    return None


def post_v2_glyph_id(data: List[UInt8], std_idx: Optional[UInt16], needle: List[UInt8]) -> Optional[UInt16]:
    var n = u16_at(data, 32)
    if not n:
        return None
    var count = Int(n.value())
    if 34 + count * 2 > len(data):
        return None
    var strings_off = 34 + count * 2
    var first_extra = Optional[UInt16]()
    var dup_extras = List[UInt16]()
    var pos = 0
    var extra = 0
    while True:
        var l = u8_at(data, strings_off + pos)
        if not l:
            break
        var ln = Int(l.value())
        if strings_off + pos + 1 + ln > len(data):
            break
        var name_idx = DEFAULT_GLYPH_NAME_COUNT + extra
        if name_idx > 0xFFFF:
            break
        var same = ln == len(needle)
        if same:
            for k in range(ln):
                if data[strings_off + pos + 1 + k] != needle[k]:
                    same = False
                    break
        if same:
            if not first_extra:
                first_extra = Optional[UInt16](UInt16(name_idx))
            elif first_extra.value() != UInt16(name_idx):
                dup_extras.append(UInt16(name_idx))
        pos += 1 + ln
        extra += 1
    if not std_idx and not first_extra:
        return None
    for gid in range(count):
        var idx = (UInt16(data[34 + gid * 2]) << 8) | UInt16(data[34 + gid * 2 + 1])
        var dup = False
        for d in dup_extras:
            if d == idx:
                dup = True
                break
        if (std_idx and std_idx.value() == idx) or (first_extra and first_extra.value() == idx) or dup:
            return Optional[UInt16](UInt16(gid))
    return None


def post_glyph_id_by_name(data: List[UInt8], name: String) -> Optional[UInt16]:
    """Lowest glyph ID carrying PostScript `name` in `post` formats 1.0 and 2.0 (ASCII names only)."""
    var needle = List[UInt8]()
    for b in name.as_bytes():
        if b >= 128:
            return None
        needle.append(b)
    var std_idx = lookup_default_glyph_id(needle)
    var version = u32_at(data, 0)
    if not version or len(data) < 32:
        return None
    if version.value() == POST_V1:
        return std_idx
    if version.value() == POST_V2:
        return post_v2_glyph_id(data, std_idx, needle)
    return None
