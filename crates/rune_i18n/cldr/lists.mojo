# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/cldr/lists.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Table data derived from Unicode CLDR, Unicode License V3.
"""Compact CLDR wide conjunction/disjunction list formatting (147 `and`, 132 `or` locale keys)
plus zero-regex Spanish (`y->e`, `o->u`) and Hebrew (`U+05D5 -> U+05D5 U+2011`) phonetic rules.

Port notes: the Rust `static` tables become functions returning fresh `List`s (the string pool and key
pools are hex strings; the `[u16; 3]` pattern records are flattened, three entries per record, with
`SAME_AS_END` as 65535). List items are a `List[String]` instead of an iterator.
"""

from rune_i18n.cldr.data_util import hex_decode, to_u8_list
from rune_i18n.cldr.fallback import fallback_chain
from rune_i18n.cldr.types import LocaleId, lookup_packed

comptime ROOT_AND = 104
comptime ROOT_OR = 99
comptime ES_AND_PAT = 30
comptime HE_AND_PAT = 42
comptime ES_OR_PAT = 26
comptime SAME_AS_END = 0xFFFF


comptime POOL_HEX = "2c2020656e202c206e6520206e6520e18da32020e18aa5e18a932020d98820e0a686e0a7b0e0a781202079202076c9992020d2bbd399d0bc2020d1962020d0b820206e612020e0a68fe0a6ace0a68220206861202c20e0a486e0a4b0e0a58b2020e0a486e0a4b0e0a58b202069202c20756720207567202c20e18ea0e18eb42020e18ea0e18eb4202061c2a020e1908ae190a0e190982020d182d0b0d182d0b0202c206128632920206128632920206f672020756e64202c20e0a4a4e0a5872020e0a4a4e0a587202061202c206b706c6520206b706c652020cebaceb1ceb9202c20616e642020616e6420206b616a20206a61202065746120d88ce2808f20d88c20d9882020d98820e2b98120e2b98120f09ea4ab2020f09ea4ab202c20617420206174202c206f67202065742020616775732020652020e0aa85e0aaa8e0ab87202c206461202064612020d7952c20e0a494e0a4b02020e0a494e0a4b0202c2061757220206175722020c3a9732020d687202c2064616e202064616e202c206e6120e38081ea8c8bea86802c206c616e20206c616e2020e18393e1839020206b61722020d0b6d399d0bdd0b520d88c2020d8acd8a7d986db952020e19e93e19eb7e19e842020e19e93e19eb7e19e84e2808b2c20e0b2aee0b2a4e0b38de0b2a4e0b3812020e0b2aee0b2a4e0b38de0b2a4e0b3812020ebb08f202c20616e692020616e6920d88c20d8aad995db812020d8aad995db81202c20e0a4a4e0a4bf2020e0a4a4e0a4bf2020c3bb202c2061e1b88d65202061e1b88d65202c20e0a491e0a4a1e0a4bce0a5872020e0a491e0a4a1e0a4bce0a587202c20e0ac85e0aca1e0acbce0ad872020e0ac85e0aca1e0acbce0ad87202c20e0b0aee0b0b0e0b0bfe0b0afe0b1812020e0b0aee0b0b0e0b0bfe0b0afe0b1812020d0b6d0b0d0bdd0b0202061286e292020e0bb81e0baa5e0bab0202069722020756e2020e0a685e0a6aee0a6b8e0a781e0a6822020e0a486e0a4a3e0a4bf202c207520207520202d20e18094e180bee18084e180b7e180ba2020e0a4b0202c20e0ac932020e0ac932020e0a885e0a8a4e0a987202c20616e2020616e20d88c20d8a7d9882020d8a7d9882020c89969202c20e0a4a4e0a4a5e0a4be2020e0a4a4e0a4a5e0a4be2020d183d0bed0bdd0bdd0b020d88c20dbbd2020dbbd20e1818a2020e1809ce18284e18288202c20e0b783e0b7842020e0b783e0b7842020696e202069796f2020646865202c20736172656e672020736172656e6720206f63682020dc9820e0aeaee0aeb1e0af8de0aeb1e0af81e0aeaee0af8d2020d0b2d0b0202020e0b981e0b8a5e0b8b0e0b981e0b8a5e0b8b0e18a952020776520206d6f2020766520d88c20d8a7d988d8b12020d8a7d988d8b120207661202076c3a0202c20e0a495e0a4a8e0a5872020e0a495e0a4a8e0a5872020c3a0746920617375c3ad20e5908ce5928ce58f8a2c206e652d206e652d206f66202c20616e61612020616e61612020e18b88e18bade1889d2020d8a3d9882020e0a6ace0a6be20206f202c207961787564202079617875642020d0b9d399d0bad0b82020d186d1962020d0b8d0bbd0b820206b6f6f202c20e0a6ace0a6be202070652020696c69202c206f202c20e18ea0e18eb4e18fb1e18ea92020e18ea0e18eb4e18fb1e18ea920206e65626f202c20e1908ae1908de191b32020e1908ae1908de191b32020d0b520206e65752020656c6c657220206f646572202061626f2020ceae20206f72202061c5ad202076c3b569202065646f20d88c20db8cd8a72020db8cd8a720e2b98120f09ea4a5f09ea4a2f09ea584f09ea4aff09ea4b5f09ea4b22020f09ea4a5f09ea4a2f09ea584f09ea4aff09ea4b5f09ea4b22020746169202c20656c6c612020656c6c6120206f7520206ec3b320206e6f202c20e0aa85e0aaa5e0aab5e0aabe2020e0aa85e0aaa5e0aab5e0aabe20206b6f2020d790d7952020e0a4afe0a4be20207961612020766167792020d5afd5a1d5b4202c2061746175202061746175202c206d6120e1bb8d2062e1bba520206d6120e1bb8d2062e1bba520ea85802065c3b06120e38081e381bee3819fe381afe381bee3819fe381af2c2075746f776f202075746f776f2020e18390e1839c20206b6574c5a96de1bbb972202c20d0bdd0b520d0b1d0bed0bbd0bcd0b0d181d0b02020d0bdd0b52020d986db952020e19eac202c20e0b285e0b2a5e0b2b5e0b2be2020e0b285e0b2a5e0b2b5e0b2be2020eb9890eb8a94202c20e0a4b5e0a4be2020e0a4b5e0a4be202c20766f2020766f202c2061616474e1babd20206161e1b88de1babd202c20e0a486e0a486e0a4a4e0a587e0a481c2a020e0a486e0a486e0a4a4e0a587e0a481c2a02c20e0ac86e0ac86e0aca4e0ad87e0ac812020e0ac86e0ac86e0aca4e0ad87e0ac81202c20e0b0b2e0b187e0b0a6e0b0be2020e0b0b2e0b187e0b0a6e0b0be2020d0b6d0b52020e0baabe0babce0bab7202061722020766169202c20e0b485e0b4b2e0b58de0b4b2e0b586e0b499e0b58de0b495e0b4bfe0b5bd2020e0b485e0b4b2e0b58de0b4b2e0b586e0b499e0b58de0b495e0b4bfe0b5bd2020d18dd181d0b2d18dd0bb202c20e0a495e0a4bfe0a482e0a4b5e0a4be2020e0a495e0a4bfe0a482e0a4b5e0a4be2020e1809ee180ade180afe180b7e18099e1809fe180afe18090e180ba2020e0ac95e0acbfe0acaee0ad8de0acace0acbe2020e0a89ce0a8bee0a8822020e1bb8d20206c7562202c20db8cd8a7202c20757461712020757461712020736175202c20d98ad8a72020d98ad8a720e1818a20e18281e180ade180afe1809de180ba2020e18281e180ade180afe1809de180ba202c20e0b784e0b79d2020e0b784e0b79d2020616c65626f2020616c692020616d6120206f7365202061752020dc90dc982020e0ae85e0aeb2e0af8de0aeb2e0aea4e0af81202c20d1912020e0b8abe0b8a3e0b8b7e0b8ad2020e18b88e18bad2020c3bd612d6461202c2070c493202070c493202076657961202c20d18fd0bad0b82020d18fd0bad0b82020d0b0d0b1d0be202c206f722020796f6b692020686fe1bab763202c2074616269202074c3a062c3ad2020e6889620e68896"


def pool() -> List[UInt8]:
    return hex_decode(POOL_HEX)


def pool_offs() -> List[Int]:
    var out: List[Int] = [
        0, 0, 2, 6, 11, 15, 19, 27, 30, 41, 44, 49, 57, 61, 65, 69,
        80, 84, 96, 107, 110, 115, 119, 128, 136, 140, 151, 161, 168, 174, 178, 183,
        192, 200, 203, 210, 216, 224, 230, 235, 240, 244, 249, 255, 261, 265, 269, 278,
        284, 289, 293, 298, 302, 308, 311, 322, 327, 331, 334, 343, 351, 357, 362, 367,
        371, 377, 382, 387, 390, 396, 402, 407, 415, 420, 430, 433, 443, 454, 467, 485,
        502, 507, 513, 518, 528, 536, 545, 553, 557, 565, 572, 587, 601, 616, 630, 648,
        665, 675, 681, 692, 696, 700, 717, 728, 732, 735, 738, 754, 759, 765, 770, 781,
        786, 790, 798, 804, 809, 821, 832, 844, 850, 854, 858, 869, 878, 886, 890, 895,
        900, 909, 917, 922, 925, 948, 954, 955, 965, 974, 978, 982, 986, 990, 1000, 1008,
        1012, 1017, 1029, 1040, 1045, 1052, 1055, 1058, 1061, 1066, 1070, 1074, 1081, 1087, 1098, 1104,
        1112, 1115, 1123, 1130, 1140, 1146, 1154, 1159, 1168, 1172, 1177, 1181, 1196, 1210, 1216, 1228,
        1239, 1243, 1248, 1255, 1261, 1266, 1270, 1274, 1279, 1285, 1290, 1298, 1304, 1333, 1359, 1364,
        1371, 1377, 1381, 1386, 1390, 1405, 1419, 1423, 1429, 1437, 1442, 1448, 1456, 1463, 1469, 1483,
        1496, 1499, 1505, 1517, 1526, 1534, 1541, 1549, 1561, 1583, 1589, 1595, 1600, 1615, 1629, 1637,
        1646, 1654, 1659, 1663, 1673, 1683, 1702, 1720, 1738, 1755, 1770, 1784, 1790, 1801, 1805, 1810,
        1843, 1875, 1887, 1905, 1922, 1951, 1971, 1982, 1987, 1992, 1999, 2006, 2012, 2017, 2024, 2030,
        2050, 2067, 2076, 2084, 2091, 2096, 2101, 2106, 2110, 2116, 2136, 2141, 2155, 2163, 2171, 2177,
        2182, 2188, 2197, 2205, 2213, 2218, 2224, 2232, 2239, 2247, 2252, 2255,
    ]
    return out^


def and_pats() -> List[Int]:
    var out: List[Int] = [
        1, 2, 65535, 1, 3, 4, 5, 6, 65535, 7, 7, 65535, 1, 8, 65535, 1,
        9, 65535, 1, 10, 65535, 1, 11, 65535, 1, 12, 65535, 1, 13, 65535, 1, 14,
        65535, 1, 15, 65535, 1, 16, 65535, 1, 17, 18, 1, 19, 65535, 1, 20, 21,
        1, 22, 23, 1, 24, 65535, 1, 1, 25, 1, 26, 65535, 1, 27, 28, 1,
        29, 65535, 1, 30, 65535, 1, 31, 32, 1, 33, 65535, 1, 34, 35, 1, 36,
        65535, 1, 37, 38, 1, 38, 65535, 1, 39, 65535, 1, 9, 65535, 1, 40, 65535,
        1, 41, 65535, 42, 43, 44, 45, 46, 47, 1, 48, 49, 1, 50, 29, 1,
        51, 65535, 1, 52, 65535, 1, 53, 65535, 1, 54, 65535, 1, 55, 56, 1, 57,
        65535, 1, 58, 59, 1, 60, 61, 1, 62, 65535, 1, 63, 65535, 1, 64, 65,
        1, 1, 53, 1, 66, 14, 67, 68, 65535, 67, 67, 65535, 1, 69, 70, 1,
        71, 65535, 1, 72, 65535, 1, 1, 73, 74, 75, 65535, 1, 76, 77, 1, 78,
        79, 1, 80, 65535, 1, 81, 82, 74, 83, 84, 1, 85, 86, 1, 87, 65535,
        1, 88, 89, 1, 90, 91, 1, 92, 93, 1, 94, 95, 1, 96, 65535, 1,
        97, 65535, 1, 1, 98, 1, 99, 65535, 1, 100, 65535, 1, 101, 65535, 1, 102,
        65535, 1, 65, 65535, 1, 103, 104, 105, 106, 65535, 1, 107, 65535, 1, 108, 109,
        1, 110, 65535, 1, 111, 112, 74, 113, 114, 1, 115, 65535, 1, 116, 117, 1,
        118, 65535, 74, 119, 120, 121, 122, 65535, 1, 123, 124, 1, 33, 24, 1, 125,
        65535, 1, 126, 65535, 1, 127, 65535, 1, 128, 129, 1, 130, 65535, 131, 131, 65535,
        1, 132, 65535, 1, 95, 65535, 1, 1, 133, 134, 135, 136, 5, 137, 65535, 1,
        138, 65535, 139, 139, 65535, 1, 140, 65535, 1, 1, 65535, 74, 141, 142, 1, 143,
        65535, 1, 144, 65535, 1, 145, 146, 1, 1, 147, 1, 148, 65535, 67, 149, 65535,
        67, 150, 65535, 67, 151, 65535, 1, 152, 153,
    ]
    return out^


def or_pats() -> List[Int]:
    var out: List[Int] = [
        1, 154, 65535, 1, 155, 156, 5, 157, 65535, 158, 158, 65535, 1, 159, 65535, 1,
        160, 65535, 1, 161, 162, 1, 163, 65535, 1, 164, 65535, 1, 165, 65535, 1, 166,
        65535, 1, 167, 159, 1, 168, 65535, 1, 169, 65535, 1, 170, 160, 1, 171, 172,
        1, 173, 65535, 1, 174, 175, 1, 176, 65535, 1, 177, 65535, 1, 178, 65535, 1,
        179, 65535, 1, 180, 65535, 1, 181, 65535, 1, 182, 65535, 1, 183, 65535, 1, 160,
        65535, 1, 184, 65535, 1, 185, 65535, 42, 186, 187, 45, 188, 189, 1, 190, 65535,
        1, 191, 192, 1, 193, 65535, 1, 194, 65535, 1, 195, 65535, 1, 196, 197, 1,
        198, 65535, 1, 199, 65535, 1, 200, 65535, 1, 201, 65535, 1, 202, 65535, 1, 203,
        65535, 1, 204, 205, 1, 206, 207, 67, 208, 65535, 1, 209, 65535, 67, 210, 211,
        1, 212, 213, 1, 214, 65535, 1, 215, 65535, 1, 216, 217, 74, 218, 65535, 1,
        219, 65535, 1, 220, 221, 1, 222, 65535, 1, 223, 224, 1, 225, 226, 1, 112,
        65535, 1, 227, 228, 1, 229, 230, 1, 231, 232, 1, 233, 234, 1, 235, 65535,
        1, 236, 65535, 1, 237, 65535, 1, 238, 65535, 1, 1, 65535, 1, 239, 240, 1,
        1, 241, 1, 242, 243, 105, 244, 65535, 1, 245, 65535, 1, 246, 65535, 1, 247,
        65535, 1, 248, 65535, 1, 249, 182, 1, 250, 251, 1, 104, 65535, 1, 252, 65535,
        1, 253, 254, 121, 255, 256, 1, 257, 258, 1, 259, 65535, 1, 260, 65535, 1,
        261, 65535, 1, 262, 65535, 1, 263, 65535, 264, 264, 65535, 1, 265, 65535, 1, 234,
        65535, 1, 266, 65535, 1, 267, 65535, 5, 268, 65535, 1, 269, 65535, 1, 270, 271,
        1, 272, 65535, 1, 273, 274, 1, 275, 65535, 1, 276, 182, 74, 186, 187, 1,
        277, 65535, 1, 278, 65535, 1, 279, 280, 67, 281, 65535, 67, 282, 65535,
    ]
    return out^


comptime AND_KEYS_HEX = "6166616b616d61726173617374617a626162656267626c6f626e6272627278627362732d4379726c636163656263687263736373776376637964616465646f696473626565656c656e656e2d303031656e2d4341656f657365746575666166662d41646c6d666966696c666f6672667967616764676c677568616865686968692d4c61746e68726873626875687969616964696569676969697369746a616a766b616b65616b67706b6b6b6b2d417261626b6d6b6e6b6f6b6f6b2d4c61746e6b736b732d446576616b756b78766b78762d446576616b78762d4f7279616b78762d54656c756b796c626c6f6c746c766d61696d6b6d6e696d726d736d746d796e656e6c6e6f6f72706170636d706c70737074726d726f72757361736168736373636e736473686e7369736b736c736f7371737273722d4c61746e73757376737773797274617465746774687469746b746f747274747567756b756e647572757a7665637669786e72796f79726c7975657975652d48616e737a687a682d484b7a682d48616e747a682d4d4f7a75"


def and_keys() -> List[UInt8]:
    return hex_decode(AND_KEYS_HEX)


def and_offs() -> List[Int]:
    var out: List[Int] = [
        0, 2, 4, 6, 8, 10, 13, 15, 17, 19, 21, 24, 26, 28, 31, 33,
        40, 42, 45, 48, 50, 53, 55, 57, 59, 61, 64, 67, 69, 71, 73, 79,
        84, 86, 88, 90, 92, 94, 101, 103, 106, 108, 110, 112, 114, 116, 118, 120,
        122, 124, 126, 133, 135, 138, 140, 142, 144, 146, 148, 150, 152, 154, 156, 158,
        160, 162, 165, 168, 170, 177, 179, 181, 183, 191, 193, 200, 202, 205, 213, 221,
        229, 231, 233, 235, 237, 239, 242, 244, 247, 249, 251, 253, 255, 257, 259, 261,
        263, 265, 268, 270, 272, 274, 276, 278, 280, 282, 285, 287, 290, 292, 295, 297,
        299, 301, 303, 305, 307, 314, 316, 318, 320, 323, 325, 327, 329, 331, 333, 335,
        337, 339, 341, 343, 345, 348, 350, 352, 355, 357, 360, 362, 365, 368, 376, 378,
        383, 390, 395, 397,
    ]
    return out^


def and_vals() -> List[Int]:
    var out: List[Int] = [
        0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 9,
        14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 28,
        29, 30, 31, 32, 33, 34, 31, 35, 36, 37, 0, 38, 38, 39, 40, 41,
        42, 43, 44, 14, 24, 45, 46, 39, 47, 48, 49, 50, 21, 39, 51, 52,
        53, 14, 54, 55, 56, 57, 58, 59, 60, 61, 62, 63, 64, 65, 66, 67,
        68, 69, 70, 71, 72, 43, 9, 73, 74, 75, 76, 77, 78, 0, 21, 79,
        80, 81, 14, 82, 39, 39, 83, 9, 84, 85, 39, 39, 86, 87, 88, 89,
        90, 91, 92, 9, 14, 93, 94, 10, 95, 96, 97, 98, 99, 100, 101, 102,
        103, 7, 27, 8, 104, 105, 106, 39, 107, 108, 109, 110, 111, 111, 112, 113,
        112, 113, 114,
    ]
    return out^


comptime OR_KEYS_HEX = "6166616b616d61726173617374617a626162656267626c6f626e62726273636163656263687263736373776376637964616465647362656c656e2d303031656e2d4341656f657365746575666166662d41646c6d666966696c666f667267616764676c677568616865686968692d4c61746e6872687362687568796961696469676969697369746a616a766b616b65616b67706b6b6b6b2d417261626b6d6b6e6b6f6b6f6b6b6f6b2d4c61746e6b756b78766b78762d446576616b78762d4f7279616b78762d54656c756b796c6f6c746c766d696d6b6d6c6d6e6d726d736d796e656e6c6e6f6f72706170636d706c707370747175726d726f7275736373636e736473686e7369736b736c736f7371737273722d4c61746e7376737773797274617465746774687469746b746f74727474756b756e647572757a7665637669786e72796f79726c7975657975652d48616e737a687a682d48616e74"


def or_keys() -> List[UInt8]:
    return hex_decode(OR_KEYS_HEX)


def or_offs() -> List[Int]:
    var out: List[Int] = [
        0, 2, 4, 6, 8, 10, 13, 15, 17, 19, 21, 24, 26, 28, 30, 32,
        35, 38, 40, 43, 45, 47, 49, 51, 54, 56, 62, 67, 69, 71, 73, 75,
        77, 84, 86, 89, 91, 93, 95, 97, 99, 101, 103, 105, 107, 114, 116, 119,
        121, 123, 125, 127, 129, 131, 133, 135, 137, 139, 141, 144, 147, 149, 156, 158,
        160, 162, 165, 173, 175, 178, 186, 194, 202, 204, 206, 208, 210, 212, 214, 216,
        218, 220, 222, 224, 226, 228, 230, 232, 234, 237, 239, 241, 243, 245, 247, 249,
        251, 253, 256, 258, 261, 263, 265, 267, 269, 271, 273, 280, 282, 284, 287, 289,
        291, 293, 295, 297, 299, 301, 303, 305, 307, 310, 312, 314, 317, 319, 322, 324,
        327, 330, 338, 340, 347,
    ]
    return out^


def or_vals() -> List[Int]:
    var out: List[Int] = [
        0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 5, 14,
        15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 24, 25, 26, 27, 28, 29,
        30, 31, 14, 32, 33, 34, 35, 33, 36, 37, 38, 39, 40, 13, 22, 41,
        42, 5, 43, 44, 45, 46, 5, 47, 48, 49, 5, 50, 51, 52, 53, 54,
        55, 56, 57, 58, 59, 60, 61, 62, 63, 64, 65, 66, 67, 9, 68, 69,
        70, 43, 71, 56, 0, 20, 72, 73, 74, 75, 76, 33, 77, 78, 79, 9,
        5, 5, 80, 81, 82, 83, 84, 85, 86, 9, 13, 20, 87, 88, 89, 90,
        91, 92, 93, 94, 95, 96, 97, 98, 99, 100, 101, 14, 102, 39, 103, 78,
        104, 104, 105, 105,
    ]
    return out^


def _resolve(keys: List[UInt8], offs: List[Int], vals: List[Int], locale: LocaleId, root: Int) -> Int:
    var v = to_u8_list(vals)
    for tag in fallback_chain(locale):
        var found = lookup_packed(keys, offs, v, List[UInt8](tag.as_bytes()))
        if found:
            return Int(found.value())
    return root


def resolve_and(locale: LocaleId) -> Int:
    return _resolve(and_keys(), and_offs(), and_vals(), locale, ROOT_AND)


def resolve_or(locale: LocaleId) -> Int:
    return _resolve(or_keys(), or_offs(), or_vals(), locale, ROOT_OR)


def _pool_str(idx: Int) -> String:
    var bytes = pool()
    var offs = pool_offs()
    return String(unsafe_from_utf8=Span(bytes)[offs[idx] : offs[idx + 1]])


def _end_after(is_or: Bool, pat: Int) -> String:
    if not is_or and pat == 100:
        return "ን"
    if is_or and pat == 67:
        return " rānei"
    if is_or and pat == 69:
        return " зэргийн аль нэг"
    return ""


def _lower(c: UInt8) -> UInt8:
    if c >= 65 and c <= 90:
        return c + 32
    return c


def _is_digit(c: UInt8) -> Bool:
    return c >= 48 and c <= 57


def _es_and_e(next: String) -> Bool:
    """Spanish `y` -> `e` before `i` / `hi` (except `hia` / `hie` diphthongs), matching CLDR/ICU4X."""
    var b = next.as_bytes()
    var n = len(b)
    if n == 0:
        return False
    var c0 = _lower(b[0])
    if c0 == 105:
        return True
    if c0 == 104 and n >= 2 and _lower(b[1]) == 105:
        if n >= 3:
            var c2 = _lower(b[2])
            return not (c2 == 97 or c2 == 101)
        return True
    return False


def _es_or_u(next: String) -> Bool:
    """Spanish `o` -> `u` before `o` / `ho` / `8*` / `11(.?ddd)*(,d*)?`, matching CLDR/ICU4X."""
    var b = next.as_bytes()
    var n = len(b)
    if n == 0:
        return False
    var c0 = _lower(b[0])
    if c0 == 111 or b[0] == 56:
        return True
    if c0 == 104 and n >= 2 and _lower(b[1]) == 111:
        return True
    if n >= 2 and b[0] == 49 and b[1] == 49:
        var p = 2
        while True:
            if (
                p + 3 < n
                and b[p] == 46
                and _is_digit(b[p + 1])
                and _is_digit(b[p + 2])
                and _is_digit(b[p + 3])
            ):
                p += 4
            elif p + 2 < n and _is_digit(b[p]) and _is_digit(b[p + 1]) and _is_digit(b[p + 2]):
                p += 3
            else:
                break
        if p < n and b[p] == 44:
            p += 1
            while p < n and _is_digit(b[p]):
                p += 1
        if p < n and (_is_digit(b[p]) or b[p] == 46 or b[p] == 44):
            return False
        return True
    return False


def _is_hebrew_script(cp: Int) -> Bool:
    return (
        (cp >= 0x0591 and cp <= 0x05C7)
        or (cp >= 0x05D0 and cp <= 0x05EA)
        or (cp >= 0x05EF and cp <= 0x05F4)
        or (cp >= 0xFB1D and cp <= 0xFB36)
        or (cp >= 0xFB38 and cp <= 0xFB3C)
        or cp == 0xFB3E
        or (cp >= 0xFB40 and cp <= 0xFB41)
        or (cp >= 0xFB43 and cp <= 0xFB44)
        or (cp >= 0xFB46 and cp <= 0xFB4F)
    )


def _he_and_hyphen(next: String) -> Bool:
    """Hebrew U+05D5 -> U+05D5 U+2011 before non-Hebrew-script leading characters."""
    for cp in next.codepoints():
        return not _is_hebrew_script(Int(cp.to_u32()))
    return False


def _end_joiner(is_or: Bool, pat: Int, default: Int, next: String) -> String:
    if not is_or and pat == ES_AND_PAT and _es_and_e(next):
        return " e "
    if not is_or and pat == HE_AND_PAT and _he_and_hyphen(next):
        return " " + chr(0x05D5) + chr(0x2011)
    if is_or and pat == ES_OR_PAT and _es_or_u(next):
        return " u "
    return _pool_str(default)


def format_list(is_or: Bool, pat: Int, items: List[String]) -> String:
    if len(items) == 0:
        return String()
    if len(items) == 1:
        return items[0]
    var pats = or_pats() if is_or else and_pats()
    var rec0 = pats[pat * 3]
    var rec1 = pats[pat * 3 + 1]
    var rec2 = pats[pat * 3 + 2]
    if len(items) == 2:
        var pair_idx = rec1 if rec2 == SAME_AS_END else rec2
        var after = _end_after(is_or, pat) if rec2 == SAME_AS_END else String("")
        var join = _end_joiner(is_or, pat, pair_idx, items[1])
        return items[0] + join + items[1] + after
    var mid = _pool_str(rec0)
    var out = items[0] + mid + items[1]
    var prev = items[2]
    for k in range(3, len(items)):
        out += mid + prev
        prev = items[k]
    out += _end_joiner(is_or, pat, rec1, prev)
    out += prev
    out += _end_after(is_or, pat)
    return out
