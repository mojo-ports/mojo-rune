# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/cldr/numbers.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Table data derived from Unicode CLDR, Unicode License V3.
"""Compact CLDR decimal formatting and digit-system tables (273 locale keys, 27 numbering systems).

Port notes: the Rust `static` tables become functions returning fresh `List`s (key pools are hex
strings). `char` constants are code points (`Int`), built back into text with `chr`. Rust's
`(sym, nu)` tuple is `SymNu`. `Decimal::split_sign` is done on the decimal text (sign char first).
"""

from rune_core.locale import DecimalSymbols
from rune_i18n.cldr.data_util import hex_decode, to_u8_list
from rune_i18n.cldr.fallback import fallback_chain
from rune_i18n.cldr.types import LocaleId, lookup_packed
from rune_i18n.decimal import Decimal

# Default CLDR root (`und`) decimal symbols index.
comptime ROOT_SYM = 14
comptime LATN_NU = 14
comptime HANIDEC_NU = 8
# CLDR root `arab` and `arabext` symbol records.
comptime ARAB_SYM = 2
comptime ARABEXT_SYM = 22


@fieldwise_init
struct SymNu(Copyable, ImplicitlyCopyable):
    var sym: Int
    var nu: Int


def affix_minus(i: Int) -> String:
    """`minus_prefix` of `AFFIXES[i]` (all CLDR decimal suffixes are empty)."""
    if i == 0:
        return "-"
    if i == 1:
        return chr(0x200E) + "-"
    if i == 2:
        return chr(0x61C) + "-"
    if i == 3:
        return chr(0x2212)
    if i == 4:
        return chr(0x200E) + chr(0x2212)
    return chr(0x200E) + "-" + chr(0x200E)


def affix_plus(i: Int) -> String:
    """`plus_prefix` of `AFFIXES[i]`."""
    if i == 0 or i == 3:
        return "+"
    if i == 1 or i == 4:
        return chr(0x200E) + "+"
    if i == 2:
        return chr(0x61C) + "+"
    return chr(0x200E) + "+" + chr(0x200E)


def dec_char(i: Int) -> Int:
    if i == 0:
        return 44
    if i == 1:
        return 46
    return 0x66B


def grp_char(i: Int) -> Int:
    var t: List[Int] = [0xA0, 44, 0x66C, 46, 39, 0x202F, 0x2E41, 0x60C]
    return t[i]


def nu_zero(i: Int) -> Int:
    var t: List[Int] = [
        0x1E950, 0x660, 0x6F0, 0x9E6, 0x11136, 0x966, 0xAE6, 0xA66, 0x3007, 0x1E140,
        0xA9D0, 0x17E0, 0xCE6, 0xED0, 48, 0xD66, 0x1810, 0xABF0, 0x1040, 0x7C0,
        0x1C50, 0xB66, 0xBE6, 0xC66, 0xE50, 0xF20, 0xA620,
    ]
    return t[i]


def hanidec_digit(i: Int) -> Int:
    var t: List[Int] = [0x3007, 0x4E00, 0x4E8C, 0x4E09, 0x56DB, 0x4E94, 0x516D, 0x4E03, 0x516B, 0x4E5D]
    return t[i]


# `sym_recs` are packed `u16`: `affix(3) | dec(2)<<3 | grp(3)<<5 | nu(5)<<8 | sec_is_2(1)<<13 | (min-1)(2)<<14`.
# All 48 CLDR decimal symbol records use `primary = 3`.
def sym_recs() -> List[Int]:
    var out: List[Int] = [
        3584, 3625, 338, 3681, 9000, 3680, 3592, 19968, 1320, 11816, 3720, 36392, 3744, 20064, 3624, 19971,
        3683, 596, 200, 3587, 3712, 20104, 597, 808, 9512, 4648, 5096, 5160, 330, 20067, 9768, 10024,
        2088, 2656, 2912, 3112, 3424, 3628, 3784, 3816, 3684, 12072, 13608, 13864, 5672, 14120, 5928, 6184,
    ]
    return out^


comptime SYM_KEYS_HEX = "6166617261721e6172616261722d424861722d42481e6c61746e61722d444a61722d444a1e6c61746e61722d445a61722d454761722d45471e6c61746e61722d455261722d45521e6c61746e61722d494c61722d494c1e6c61746e61722d495161722d49511e6c61746e61722d4a4f61722d4a4f1e6c61746e61722d4b4d61722d4b4d1e6c61746e61722d4b5761722d4b571e6c61746e61722d4c4261722d4c421e6c61746e61722d4c5961722d4d4161722d4d5261722d4d521e6c61746e61722d4f4d61722d4f4d1e6c61746e61722d505361722d50531e6c61746e61722d514161722d51411e6c61746e61722d534161722d53411e6c61746e61722d534461722d53441e6c61746e61722d534f61722d534f1e6c61746e61722d535361722d53531e6c61746e61722d535961722d53591e6c61746e61722d544461722d54441e6c61746e61722d544e61722d594561722d59451e6c61746e617361731e6c61746e617374617a6261626562676267636267631e6c61746e62686f62686f1e6c61746e626c6f626e626e1e6c61746e62726272786272781e64657661627362732d4379726c6275616361637363766461646564652d415464652d434864652d4c49646f691e646576616473626565656c656e2d4154656e2d4245656e2d4348656e2d435a656e2d4445656e2d444b656e2d4545656e2d4553656e2d4649656e2d4652656e2d4745656e2d4855656e2d4944656e2d494e656e2d4954656e2d4c54656e2d4c56656e2d4e4c656e2d4e4f656e2d504c656e2d5054656e2d524f656e2d5345656e2d5349656e2d534b656e2d5541656e2d5a41656f657365732d34313965732d415265732d424f65732d434c65732d434f65732d435265732d454365732d505965732d555965732d564565746575666166611e6c61746e66662d41646c6d66662d41646c6d1e6c61746e6669666f667266722d434166722d434866722d4c5566722d4d416679676c677567751e67756a726865686968691e6465766168726873626874687568796961696469656973697469742d43486a766a761e6a6176616b616b65616b67706b6b6b6d1e6b686d726b6e1e6b6e64616b6f6b6b6f6b1e646576616b6f6b2d4c61746e6b736b731e6c61746e6b756b78766b78762d446576616b78762d446576611e646576616b78762d4f7279616b78762d4f7279611e6f7279616b78762d54656c756b78762d54656c751e74656c756b796c626c696a6c6d6f6c6f6c6f1e6c616f6f6c746c766d61691e646576616d6b6d6c6d6c1e6d6c796d6d6e696d6e691e6c61746e6d726d721e6c61746e6d732d424e6d732d49446d796d791e6c61746e6e64736e656e651e6c61746e6e6c6e6f6e716f6e716f1e6c61746e6f636f726f721e6f727961706170611e67757275706c706d73707370731e6c61746e707470742d414f70742d505471752d424f72616a72616a1e6c61746e726d726f727572752d55417277736173611e6c61746e7361687361747361741e6c61746e736373636e736473641e6c61746e736b736c7371737273722d4c61746e7375737673772d4344737a6c746174611e74616d6c64656374612d4d5974612d4d591e74616d6c64656374612d534774612d53471e74616d6c646563746574651e74656c75746774681e74686169746b746e7472747474797675671e61726162657874756b756e64757275721e6172616265787475722d494e75722d494e1e6c61746e757a757a2d4379726c7665637669766d77776f7868786e72786e721e6465766179726c7975651e68616e696465637975652d48616e731e68616e696465637a681e68616e696465637a682d48616e741e68616e69646563"


def sym_keys() -> List[UInt8]:
    return hex_decode(SYM_KEYS_HEX)


def sym_offs() -> List[Int]:
    var out: List[Int] = [
        0, 2, 4, 11, 16, 26, 31, 41, 46, 51, 61, 66, 76, 81, 91, 96,
        106, 111, 121, 126, 136, 141, 151, 156, 166, 171, 176, 181, 191, 196, 206, 211,
        221, 226, 236, 241, 251, 256, 266, 271, 281, 286, 296, 301, 311, 316, 326, 331,
        336, 346, 348, 355, 358, 360, 362, 364, 366, 369, 377, 380, 388, 391, 393, 400,
        402, 405, 413, 415, 422, 425, 427, 429, 431, 433, 435, 440, 445, 450, 458, 461,
        463, 465, 470, 475, 480, 485, 490, 495, 500, 505, 510, 515, 520, 525, 530, 535,
        540, 545, 550, 555, 560, 565, 570, 575, 580, 585, 590, 595, 600, 602, 604, 610,
        615, 620, 625, 630, 635, 640, 645, 650, 655, 657, 659, 661, 668, 675, 687, 689,
        691, 693, 698, 703, 708, 713, 715, 717, 719, 726, 728, 730, 737, 739, 742, 744,
        746, 748, 750, 752, 754, 756, 758, 763, 765, 772, 774, 777, 780, 782, 789, 796,
        799, 807, 815, 817, 824, 826, 829, 837, 850, 858, 871, 879, 892, 894, 896, 899,
        902, 904, 911, 913, 915, 923, 925, 927, 934, 937, 945, 947, 954, 959, 964, 966,
        973, 976, 978, 985, 987, 989, 992, 1000, 1002, 1004, 1011, 1013, 1020, 1022, 1025, 1027,
        1034, 1036, 1041, 1046, 1051, 1054, 1062, 1064, 1066, 1068, 1073, 1075, 1077, 1084, 1087, 1090,
        1098, 1100, 1103, 1105, 1112, 1114, 1116, 1118, 1120, 1127, 1129, 1131, 1136, 1139, 1141, 1151,
        1156, 1169, 1174, 1187, 1189, 1196, 1198, 1205, 1207, 1209, 1211, 1213, 1216, 1226, 1228, 1231,
        1233, 1243, 1248, 1258, 1260, 1267, 1270, 1272, 1275, 1277, 1279, 1282, 1290, 1293, 1304, 1320,
        1330, 1345,
    ]
    return out^


def sym_vals() -> List[Int]:
    var out: List[Int] = [
        0, 1, 2, 2, 1, 2, 1, 3, 2, 1, 2, 1, 2, 1, 2, 1,
        2, 1, 2, 1, 2, 1, 2, 3, 3, 3, 2, 3, 2, 1, 2, 1,
        2, 1, 2, 1, 2, 1, 2, 1, 2, 1, 2, 1, 2, 1, 3, 2,
        1, 4, 9, 5, 5, 6, 7, 7, 8, 14, 8, 14, 0, 4, 9, 0,
        9, 24, 5, 5, 0, 5, 0, 0, 5, 5, 0, 10, 10, 8, 5, 11,
        5, 5, 5, 10, 0, 5, 5, 0, 5, 0, 12, 12, 0, 5, 9, 5,
        0, 0, 5, 0, 5, 0, 5, 0, 5, 0, 0, 0, 12, 13, 14, 5,
        5, 5, 5, 0, 5, 5, 5, 5, 15, 16, 17, 37, 18, 38, 19, 16,
        12, 0, 20, 5, 5, 5, 5, 9, 30, 1, 9, 24, 16, 5, 0, 7,
        7, 13, 5, 7, 5, 13, 21, 5, 33, 7, 0, 5, 0, 34, 35, 9,
        24, 9, 22, 39, 5, 9, 9, 24, 9, 42, 9, 45, 0, 5, 5, 20,
        5, 36, 19, 7, 8, 5, 9, 41, 23, 14, 24, 9, 5, 5, 25, 14,
        5, 24, 9, 5, 19, 26, 39, 0, 9, 42, 9, 31, 7, 5, 22, 40,
        5, 0, 7, 5, 8, 14, 12, 5, 0, 7, 5, 24, 9, 0, 27, 14,
        5, 5, 28, 14, 0, 29, 7, 5, 5, 5, 19, 5, 0, 9, 43, 14,
        44, 14, 44, 9, 46, 0, 47, 0, 10, 5, 0, 6, 22, 0, 14, 1,
        22, 22, 1, 0, 0, 12, 5, 5, 5, 6, 9, 24, 5, 32, 32, 32,
        32,
    ]
    return out^


comptime NU_KEYS_HEX = "61646c6d617261626172616265787462656e6763616b6d6465766167756a726775727568616e69646563686d6e706a6176616b686d726b6e64616c616f6f6c61746e6d6c796d6d6f6e676d7465696d796d726e6b6f6f6f6c636b6f72796174616d6c64656374656c75746861697469627476616969"


def nu_keys() -> List[UInt8]:
    return hex_decode(NU_KEYS_HEX)


def nu_offs() -> List[Int]:
    var out: List[Int] = [
        0, 4, 8, 15, 19, 23, 27, 31, 35, 42, 46, 50, 54, 58, 62, 66,
        70, 74, 78, 82, 86, 90, 94, 101, 105, 109, 113, 117,
    ]
    return out^


def nu_vals() -> List[Int]:
    var out: List[Int] = [
        0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15,
        16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26,
    ]
    return out^


def _lookup_numsys(name: String) -> Optional[Int]:
    var found = lookup_packed(nu_keys(), nu_offs(), to_u8_list(nu_vals()), List[UInt8](name.as_bytes()))
    if found:
        return Int(found.value())
    return None


def resolve(locale: LocaleId) -> SymNu:
    """Resolves `(sym_idx, nu_idx)` with numbering-system-aware `-u-nu-*` fallback."""
    var recs = sym_recs()
    var keys = sym_keys()
    var offs = sym_offs()
    var vals = to_u8_list(sym_vals())
    var chain = fallback_chain(locale)
    var has_nu = Bool(locale.numsys)
    var explicit_nu = String("")
    if has_nu:
        explicit_nu = locale.numsys.value().text
    var explicit_sym: Optional[Int] = None
    if has_nu:
        for tag in chain:
            var tb = tag.as_bytes()
            var nb = explicit_nu.as_bytes()
            if len(tb) + 1 + len(nb) <= 32:
                var buf = List[UInt8](tb)
                buf.append(0x1E)
                for c in nb:
                    buf.append(c)
                var found = lookup_packed(keys, offs, vals, buf)
                if found:
                    explicit_sym = Int(found.value())
                    break
    var explicit_nu_idx: Optional[Int] = None
    if has_nu:
        explicit_nu_idx = _lookup_numsys(explicit_nu)
    var sym: Int
    if explicit_sym:
        sym = explicit_sym.value()
    else:
        var base_sym = ROOT_SYM
        for tag in chain:
            var found = lookup_packed(keys, offs, vals, List[UInt8](tag.as_bytes()))
            if found:
                base_sym = Int(found.value())
                break
        var base_nu = (recs[base_sym] >> 8) & 0x1F
        sym = base_sym
        var differs = not explicit_nu_idx or explicit_nu_idx.value() != base_nu
        if has_nu and explicit_nu == "arab" and differs:
            sym = ARAB_SYM
        elif has_nu and explicit_nu == "arabext" and differs:
            sym = ARABEXT_SYM
    var default_nu = (recs[sym] >> 8) & 0x1F
    var nu = default_nu
    if explicit_nu_idx:
        nu = explicit_nu_idx.value()
    return SymNu(sym, nu)


def symbols(sym: Int) -> DecimalSymbols:
    var rec = sym_recs()[sym]
    return DecimalSymbols.new(dec_char((rec >> 3) & 0x03), grp_char((rec >> 5) & 0x07))


def _push_digit(mut out: String, b: UInt8, nu: Int):
    var d = Int(b) - 48
    if nu == LATN_NU:
        out += chr(Int(b))
    elif nu == HANIDEC_NU:
        out += chr(hanidec_digit(d))
    else:
        out += chr(nu_zero(nu) + d)


def _push_digits(mut out: String, digits: String, nu: Int):
    if nu == LATN_NU:
        out += digits
    else:
        for b in digits.as_bytes():
            _push_digit(out, b, nu)


def format_decimal(sym: Int, nu: Int, value: Decimal) -> String:
    var b = value.text.as_bytes()
    var sign = 0
    var start = 0
    if len(b) > 0 and (b[0] == 45 or b[0] == 43):
        sign = Int(b[0])
        start = 1
    var dot = -1
    for k in range(start, len(b)):
        if b[k] == 46:
            dot = k
            break
    var int_part = String(unsafe_from_utf8=b[start:] if dot < 0 else b[start:dot])
    var frac_part = String("") if dot < 0 else String(unsafe_from_utf8=b[dot + 1 :])
    var rec = sym_recs()[sym]
    var affix = rec & 0x07
    var dec = dec_char((rec >> 3) & 0x03)
    var grp = grp_char((rec >> 5) & 0x07)
    var sec = 2 if ((rec >> 13) & 1) != 0 else 3
    var min_group = ((rec >> 14) & 0x03) + 1
    var n = int_part.byte_length()
    var use_group = n > 2 + min_group

    var out = String()
    if sign == 45:
        out += affix_minus(affix)
    elif sign == 43:
        out += affix_plus(affix)
    if use_group:
        var idx = 0
        for c in int_part.as_bytes():
            _push_digit(out, c, nu)
            var mag = n - 1 - idx
            if mag >= 3 and (mag - 3) % sec == 0:
                out += chr(grp)
            idx += 1
    else:
        _push_digits(out, int_part, nu)
    if frac_part.byte_length() > 0:
        out += chr(dec)
        _push_digits(out, frac_part, nu)
    return out
