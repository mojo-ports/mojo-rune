# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/cldr/likely.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Table data derived from Unicode CLDR, Unicode License V3.
"""Full CLDR likely-subtags lookup (common + extended, 7787 entries across 178 scripts)
and UTS #35 Add Likely Subtags expansion.

Port notes: the Rust `static` tables become functions returning fresh `List[Int]`s (the generator is a
mechanical transcription of upstream's arrays; the language table lives in `lang_subtags.mojo`). Rust
`Option<(Script, Region)>` results become small structs (`ScriptRegion`, `LangRegion`, `LangScript`)
and the `maximize` tuple becomes `Maximized`. Scripts, regions and languages are the text wrappers
of `cldr/types.mojo`. Binary searches use the same sorted keys as upstream.
"""

from rune_i18n.cldr.lang_subtags import L_COUNT, l_data, l_pair_script, l_pair_region
from rune_i18n.cldr.types import Lang, Script, Region


@fieldwise_init
struct ScriptRegion(Copyable):
    var script: Script
    var region: Region


@fieldwise_init
struct LangRegion(Copyable):
    var lang: Lang
    var region: Region


@fieldwise_init
struct LangScript(Copyable):
    var lang: Lang
    var script: Script


@fieldwise_init
struct Maximized(Copyable):
    var lang: Lang
    var script: Optional[Script]
    var region: Optional[Region]


def scripts() -> List[String]:
    var out: List[String] = [
        "Adlm",
        "Aghb",
        "Ahom",
        "Arab",
        "Armi",
        "Armn",
        "Avst",
        "Bali",
        "Bamu",
        "Bass",
        "Batk",
        "Beng",
        "Berf",
        "Bhks",
        "Bopo",
        "Brah",
        "Brai",
        "Bugi",
        "Buhd",
        "Cakm",
        "Cans",
        "Cari",
        "Cham",
        "Cher",
        "Chrs",
        "Copt",
        "Cpmn",
        "Cprt",
        "Cyrl",
        "Deva",
        "Diak",
        "Dogr",
        "Dupl",
        "Egyp",
        "Elba",
        "Elym",
        "Ethi",
        "Gara",
        "Geor",
        "Glag",
        "Gong",
        "Gonm",
        "Goth",
        "Gran",
        "Grek",
        "Gujr",
        "Gukh",
        "Guru",
        "Hanb",
        "Hang",
        "Hani",
        "Hano",
        "Hans",
        "Hant",
        "Hatr",
        "Hebr",
        "Hira",
        "Hluw",
        "Hmng",
        "Hmnp",
        "Hung",
        "Ital",
        "Jamo",
        "Java",
        "Jpan",
        "Kali",
        "Kana",
        "Kawi",
        "Khar",
        "Khmr",
        "Khoj",
        "Kits",
        "Knda",
        "Kore",
        "Krai",
        "Kthi",
        "Lana",
        "Laoo",
        "Latf",
        "Latg",
        "Latn",
        "Lepc",
        "Limb",
        "Lina",
        "Linb",
        "Lisu",
        "Lyci",
        "Lydi",
        "Mahj",
        "Maka",
        "Mand",
        "Mani",
        "Marc",
        "Medf",
        "Mend",
        "Merc",
        "Mero",
        "Mlym",
        "Modi",
        "Mong",
        "Mroo",
        "Mtei",
        "Mult",
        "Mymr",
        "Nagm",
        "Nand",
        "Narb",
        "Nbat",
        "Newa",
        "Nkoo",
        "Ogam",
        "Olck",
        "Onao",
        "Orkh",
        "Orya",
        "Osge",
        "Osma",
        "Ougr",
        "Palm",
        "Pauc",
        "Perm",
        "Phag",
        "Phli",
        "Phlp",
        "Phnx",
        "Plrd",
        "Prti",
        "Rjng",
        "Rohg",
        "Runr",
        "Samr",
        "Sarb",
        "Saur",
        "Sgnw",
        "Shaw",
        "Shrd",
        "Sidd",
        "Sidt",
        "Sind",
        "Sinh",
        "Sogd",
        "Sogo",
        "Sora",
        "Soyo",
        "Sund",
        "Sunu",
        "Sylo",
        "Syrc",
        "Tagb",
        "Takr",
        "Tale",
        "Talu",
        "Taml",
        "Tang",
        "Tavt",
        "Tayo",
        "Telu",
        "Tfng",
        "Tglg",
        "Thaa",
        "Thai",
        "Tibt",
        "Tirh",
        "Tnsa",
        "Todr",
        "Tols",
        "Toto",
        "Tutg",
        "Ugar",
        "Vaii",
        "Vith",
        "Wara",
        "Wcho",
        "Xpeo",
        "Xsux",
        "Yezi",
        "Yiii",
        "Zanb",
    ]
    return out^


def ls_keys() -> List[Int]:
    var out: List[Int] = [
        282960, 410422, 410475, 410486, 475139, 536650, 958503, 1425542, 1622016, 2108213, 2214458, 2973699, 3055619, 3055644, 3055791, 3088387,
        3088464, 3221074, 3365414, 3419757, 3455312, 3522659, 3681845, 4202499, 4205691, 4268061, 4268135, 4268171, 4268192, 4314140, 4314192, 5013533,
        5013574, 5013642, 5150102, 5300227, 5562396, 5624349, 5718019, 6726964, 6881294, 6881328, 6881333,
    ]
    return out^


def ls_region() -> List[Int]:
    var out: List[Int] = [
        512, 225, 249, 493, 226, 222, 33, 158, 170, 517, 287, 66, 225, 13, 161, 66,
        512, 222, 161, 170, 482, 66, 517, 401, 66, 222, 325, 297, 502, 463, 512, 222,
        222, 222, 66, 401, 286, 354, 6, 66, 517, 517, 517,
    ]
    return out^


def lr_keys() -> List[Int]:
    var out: List[Int] = [
        72417792, 121635041, 121635042, 121635279, 538968129, 538968536, 539689477, 761266182, 761266242, 761266402, 761266502, 782237709, 782237722, 782237857, 782237921, 782237922,
        782237984, 782238203, 790626370, 790626816, 861536417, 884539874, 901775426, 912261175, 942539079, 942539269, 1075839377, 1092616414, 1092616489, 1092616517, 1092616694, 1104413135,
        1104413184, 1283457246, 1312817469, 1312817609, 1312817664, 1318387778, 1356857745, 1423966494, 1423966534, 1439826274, 1463812102, 1463812162, 1722089538, 1761607701, 1761607720, 1761607838,
        1761607842, 1761607873, 1761607892, 1761608007, 1761608071, 1761608076, 1761608078, 1761608166, 1761608182, 1761608197, 1761608219, 1761608240,
    ]
    return out^


def lr_script() -> List[Int]:
    var out: List[Int] = [
        80, 3, 3, 28, 3, 3, 53, 3, 3, 3, 3, 28, 28, 28, 3, 3,
        3, 28, 3, 80, 38, 80, 99, 3, 53, 53, 3, 29, 139, 103, 160, 28,
        80, 29, 80, 80, 80, 150, 3, 28, 28, 29, 3, 28, 52, 53, 53, 53,
        53, 53, 53, 53, 53, 53, 53, 53, 53, 53, 53, 53,
    ]
    return out^


def sr_keys() -> List[Int]:
    var out: List[Int] = [
        196614, 196634, 196648, 196663, 196674, 196766, 196820, 196830, 196834, 196876, 196933, 196934, 196941, 196953, 197009, 197110,
        197112, 197120, 197252, 1835014, 1835020, 1835034, 1835035, 1835041, 1835169, 1835182, 1835234, 1835275, 1835324, 1835325, 1835331, 1835334,
        1835465, 1835469, 1835487, 1835512, 1835520, 1835529, 1835554, 1835617, 1900590, 1900684, 1900877, 1900898, 1900945, 2359418, 2884096, 3473461,
        3473474, 3604953, 3605001, 3605019, 3866645, 3866772, 3866786, 3866911, 3866949, 3867110, 3867126, 4981061, 5242885, 5242886, 5242893, 5242910,
        5242913, 5242926, 5242935, 5242946, 5242957, 5242984, 5242991, 5243002, 5243004, 5243054, 5243073, 5243100, 5243102, 5243105, 5243106, 5243129,
        5243153, 5243166, 5243168, 5243177, 5243193, 5243203, 5243205, 5243207, 5243210, 5243214, 5243234, 5243281, 5243343, 5243352, 5243367, 5243373,
        5243378, 5243382, 5243388, 5243397, 5243401, 5243509, 6750430, 6750710, 7143748, 10485826, 10486028, 10486047, 10551342,
    ]
    return out^


def sr_lang() -> List[Int]:
    var out: List[Int] = [
        6176, 1856, 13920, 13920, 21728, 22080, 13920, 22080, 6176, 3393, 18695, 11616, 22080, 8224, 22080, 13505,
        6176, 1539, 20194, 11297, 13664, 1856, 20032, 2272, 1088, 13664, 11297, 12064, 21856, 20032, 13664, 13760,
        2272, 20032, 21856, 20704, 11332, 21856, 22336, 20032, 14496, 8486, 2319, 14496, 2710, 20768, 2296, 26277,
        26277, 25888, 25888, 25888, 8650, 8650, 8650, 8650, 8650, 8650, 8650, 20117, 5568, 20832, 11936, 5568,
        5568, 5568, 5568, 26656, 21056, 6720, 5568, 5568, 5568, 5568, 5568, 5568, 5568, 5568, 20832, 5568,
        6720, 5568, 5568, 5568, 6720, 20000, 11299, 5568, 6720, 5568, 5568, 5568, 11852, 5568, 5568, 11936,
        6720, 5568, 6720, 21078, 16768, 5568, 11540, 13783, 2464, 12400, 11412, 11412, 4928,
    ]
    return out^


def s_keys() -> List[Int]:
    var out: List[Int] = [
        0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15,
        16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31,
        32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 47,
        48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 59, 60, 61, 62, 63,
        64, 65, 66, 67, 68, 69, 70, 71, 72, 73, 74, 75, 76, 77, 81, 82,
        83, 84, 85, 86, 87, 88, 89, 90, 91, 92, 93, 94, 95, 96, 97, 98,
        99, 100, 101, 102, 103, 104, 105, 106, 107, 108, 109, 110, 111, 112, 113, 114,
        115, 116, 117, 118, 119, 120, 121, 122, 123, 124, 125, 126, 127, 128, 129, 130,
        131, 132, 133, 134, 135, 136, 137, 138, 139, 140, 141, 142, 143, 144, 145, 146,
        147, 148, 149, 150, 151, 152, 153, 154, 155, 156, 157, 158, 159, 160, 161, 162,
        163, 164, 165, 166, 167, 168, 169, 170, 171, 172, 173, 174, 175, 176, 177,
    ]
    return out^


def s_lang() -> List[Int]:
    var out: List[Int] = [
        6336, 24615, 1295, 1600, 1603, 8992, 1184, 2094, 2104, 2673, 2115, 2496, 26663, 19488, 26880, 16737,
        6720, 2727, 2421, 3184, 9888, 24690, 3405, 3346, 24687, 3568, 21956, 5241, 19104, 8480, 4800, 4585,
        6720, 5369, 20000, 1603, 1440, 24032, 11296, 3744, 24167, 5735, 7668, 19488, 5504, 7840, 7890, 16416,
        26880, 11744, 26880, 8654, 26880, 26880, 1603, 8352, 10272, 8597, 8650, 14071, 8864, 5780, 11744, 10944,
        10272, 5497, 10272, 11319, 16612, 11680, 19584, 26996, 11712, 11744, 2096, 2319, 14820, 12768, 12464, 12582,
        12322, 7609, 12595, 24963, 24964, 8480, 13355, 14138, 25006, 2528, 4518, 13486, 25010, 25010, 13696, 13888,
        13760, 13903, 13769, 19826, 14112, 21970, 19488, 25025, 1603, 14519, 13358, 19681, 19508, 21970, 16011, 15936,
        15969, 19936, 16041, 1603, 3716, 11968, 13128, 16428, 16428, 16654, 8612, 25106, 18602, 18695, 14830, 19888,
        25185, 19514, 1637, 5568, 19488, 19488, 25188, 19584, 19744, 19943, 19943, 20034, 3495, 20128, 20154, 20268,
        20274, 20567, 4585, 20612, 11522, 20512, 21255, 2452, 21290, 20640, 26856, 6444, 4800, 20736, 2528, 13353,
        14964, 20000, 11861, 21263, 19488, 21729, 22569, 20000, 8675, 14800, 16559, 1387, 11936, 9504, 3495,
    ]
    return out^


def s_region() -> List[Int]:
    var out: List[Int] = [
        170, 26, 222, 111, 226, 13, 226, 212, 65, 304, 212, 30, 472, 222, 517, 222,
        148, 212, 398, 30, 53, 512, 560, 539, 546, 111, 77, 77, 463, 222, 334, 222,
        148, 111, 12, 226, 124, 482, 161, 33, 222, 222, 521, 222, 174, 222, 354, 222,
        517, 278, 66, 398, 66, 517, 225, 220, 250, 512, 287, 539, 203, 228, 278, 212,
        250, 325, 250, 212, 401, 268, 222, 66, 222, 278, 222, 222, 502, 287, 222, 222,
        174, 174, 66, 512, 512, 222, 212, 226, 66, 66, 345, 480, 472, 472, 222, 222,
        66, 30, 222, 401, 325, 222, 222, 469, 249, 354, 170, 213, 222, 222, 326, 222,
        539, 483, 66, 493, 325, 463, 66, 226, 66, 288, 66, 226, 212, 325, 473, 220,
        629, 222, 539, 158, 222, 222, 512, 222, 297, 546, 546, 222, 326, 212, 354, 30,
        225, 398, 222, 66, 66, 222, 66, 560, 560, 222, 313, 398, 334, 502, 66, 222,
        222, 12, 222, 222, 222, 493, 304, 12, 222, 222, 226, 225, 161, 66, 326,
    ]
    return out^


def r_keys() -> List[Int]:
    var out: List[Int] = [
        4, 5, 6, 12, 13, 15, 18, 19, 20, 23, 24, 26, 27, 30, 31, 32,
        33, 34, 35, 36, 38, 40, 41, 43, 44, 46, 48, 51, 55, 56, 58, 59,
        60, 61, 64, 65, 66, 67, 70, 73, 74, 75, 77, 78, 83, 88, 89, 93,
        104, 105, 107, 109, 111, 112, 122, 123, 124, 139, 145, 148, 157, 161, 162, 164,
        168, 170, 172, 173, 174, 176, 179, 193, 196, 200, 202, 203, 211, 212, 220, 222,
        225, 226, 227, 228, 249, 250, 265, 267, 268, 273, 276, 278, 283, 286, 287, 288,
        295, 297, 305, 306, 307, 308, 311, 313, 315, 316, 317, 318, 319, 323, 324, 325,
        326, 327, 329, 330, 332, 333, 334, 336, 337, 338, 339, 341, 343, 347, 350, 353,
        354, 377, 391, 395, 396, 397, 398, 401, 402, 403, 408, 409, 410, 413, 415, 417,
        447, 457, 461, 463, 465, 469, 471, 472, 473, 477, 478, 479, 481, 482, 483, 486,
        487, 488, 490, 493, 498, 500, 501, 502, 504, 505, 506, 507, 508, 509, 512, 516,
        517, 520, 521, 527, 545, 546, 547, 551, 560, 567, 578, 591, 609, 629, 644, 673,
        1096,
    ]
    return out^


def r_lang() -> List[Int]:
    var out: List[Int] = [
        3104, 1600, 6176, 20000, 8992, 17024, 5728, 19872, 4256, 14720, 20160, 1856, 2656, 2496, 14720, 6720,
        2272, 1600, 18880, 6720, 6720, 13920, 5728, 16432, 17024, 4928, 14816, 19104, 13920, 6720, 19680, 6720,
        4256, 6720, 5728, 6720, 26880, 5728, 5728, 5728, 17024, 16432, 5504, 3680, 4256, 6720, 4128, 5728,
        1600, 5728, 5728, 5760, 1600, 1600, 20768, 5728, 1440, 6432, 6624, 6720, 6720, 11296, 6720, 1376,
        11648, 6720, 6720, 5728, 5504, 5728, 17024, 26880, 5728, 8768, 8832, 8864, 5728, 9344, 8352, 8480,
        1600, 6176, 9824, 9856, 1600, 10272, 20192, 12064, 11680, 1600, 11744, 11744, 1600, 19104, 12768, 1600,
        4256, 19744, 20096, 12928, 6720, 12992, 1600, 1600, 6720, 18912, 20032, 6720, 13536, 13664, 2464, 14112,
        13760, 26880, 6720, 1600, 13952, 6720, 4800, 5728, 13920, 17024, 1216, 6720, 8224, 5728, 14720, 14400,
        14496, 1600, 5728, 5728, 6720, 21001, 6444, 22080, 16768, 6720, 5728, 1600, 17024, 16437, 7616, 1600,
        6720, 18912, 20032, 19104, 19168, 1600, 6720, 1600, 20160, 19840, 14400, 19808, 9856, 24032, 19936, 14720,
        1600, 17024, 5728, 1600, 1600, 6720, 6720, 20736, 20704, 20844, 17024, 20832, 1600, 20960, 21056, 21196,
        26880, 20192, 21856, 20192, 5728, 22336, 9856, 5728, 22816, 2336, 6720, 19872, 20000, 1600, 6720, 19904,
        5728,
    ]
    return out^


def r_script() -> List[Int]:
    var out: List[Int] = [
        80, 3, 3, 80, 5, 80, 80, 80, 80, 80, 80, 80, 80, 11, 80, 80,
        28, 3, 80, 80, 80, 80, 80, 80, 80, 161, 80, 28, 3, 80, 80, 80,
        80, 80, 80, 80, 52, 80, 80, 80, 80, 80, 44, 80, 80, 80, 80, 80,
        3, 80, 80, 80, 3, 3, 36, 80, 36, 80, 80, 80, 80, 38, 80, 80,
        80, 80, 80, 80, 44, 80, 80, 53, 80, 80, 80, 80, 80, 80, 55, 29,
        3, 3, 80, 80, 3, 64, 80, 28, 69, 3, 73, 73, 3, 28, 77, 3,
        80, 139, 80, 80, 80, 80, 3, 3, 80, 80, 80, 80, 80, 28, 80, 103,
        28, 53, 80, 3, 80, 80, 159, 80, 80, 80, 80, 80, 80, 80, 80, 80,
        29, 3, 80, 80, 80, 80, 80, 3, 80, 80, 80, 3, 80, 80, 80, 3,
        80, 80, 28, 28, 80, 3, 80, 3, 80, 80, 80, 80, 80, 80, 80, 80,
        3, 80, 80, 3, 3, 80, 80, 160, 28, 80, 80, 80, 3, 80, 80, 80,
        53, 80, 28, 80, 80, 80, 80, 80, 80, 80, 80, 80, 80, 3, 80, 80,
        80,
    ]
    return out^


def _pack_lang(lang: Lang) -> Optional[Int]:
    var b = lang.text.as_bytes()
    var n = len(b)
    if n < 2 or n > 3:
        return None
    if b[0] < 97 or b[1] < 97:
        return None
    var c0 = Int(b[0]) - 97
    var c1 = Int(b[1]) - 97
    var c2 = 0
    if n == 3:
        if b[2] < 97:
            return None
        c2 = Int(b[2]) - 97 + 1
    if c0 >= 26 or c1 >= 26 or c2 > 26:
        return None
    return ((c0 + 1) << 10) | ((c1 + 1) << 5) | c2


def _unpack_lang(v: Int) -> Lang:
    var c0 = 97 + (((v >> 10) & 0x1F) - 1)
    var c1 = 97 + (((v >> 5) & 0x1F) - 1)
    var c2 = v & 0x1F
    if c2 == 0:
        return Lang(chr(c0) + chr(c1))
    return Lang(chr(c0) + chr(c1) + chr(97 + (c2 - 1)))


def _pack_script(script: Script) -> Optional[Int]:
    var all = scripts()
    for i in range(len(all)):
        if all[i] == script.text:
            return i
    return None


def _pack_region(region: Region) -> Optional[Int]:
    var b = region.text.as_bytes()
    if len(b) == 2 and b[0] >= 65 and b[0] <= 90 and b[1] >= 65 and b[1] <= 90:
        return 1 + (Int(b[0]) - 65) * 26 + (Int(b[1]) - 65)
    if len(b) == 3 and b[0] >= 48 and b[0] <= 57 and b[1] >= 48 and b[1] <= 57 and b[2] >= 48 and b[2] <= 57:
        return 677 + (Int(b[0]) - 48) * 100 + (Int(b[1]) - 48) * 10 + (Int(b[2]) - 48)
    return None


def _unpack_region(v: Int) -> Region:
    if v <= 676:
        var idx = v - 1
        return Region(chr(65 + idx // 26) + chr(65 + idx % 26))
    var n = v - 677
    return Region(chr(48 + n // 100) + chr(48 + (n // 10) % 10) + chr(48 + n % 10))


def _search(keys: List[Int], k: Int) -> Int:
    """Index of `k` in the sorted `keys`, or -1."""
    var lo = 0
    var hi = len(keys)
    while lo < hi:
        var mid = lo + (hi - lo) // 2
        if keys[mid] < k:
            lo = mid + 1
        elif keys[mid] > k:
            hi = mid
        else:
            return mid
    return -1


def get_l(lang: Lang) -> Optional[ScriptRegion]:
    var packed = _pack_lang(lang)
    if not packed:
        return None
    var needle = packed.value()
    var data = l_data()
    var lo = 0
    var hi = L_COUNT
    while lo < hi:
        var mid = lo + (hi - lo) // 2
        var off = mid * 3
        var w = (Int(data[off]) << 16) | (Int(data[off + 1]) << 8) | Int(data[off + 2])
        var key = w >> 9
        if key < needle:
            lo = mid + 1
        elif key > needle:
            hi = mid
        else:
            var pair = w & 0x1FF
            var s = Script(scripts()[Int(l_pair_script()[pair])])
            var r = _unpack_region(Int(l_pair_region()[pair]))
            return ScriptRegion(s^, r^)
    return None


def get_lr(lang: Lang, region: Region) -> Optional[Script]:
    var pl = _pack_lang(lang)
    if not pl:
        return None
    var pr = _pack_region(region)
    if not pr:
        return None
    var k = (pl.value() << 16) | pr.value()
    var i = _search(lr_keys(), k)
    if i < 0:
        return None
    return Script(scripts()[lr_script()[i]])


def get_ls(lang: Lang, script: Script) -> Optional[Region]:
    var pl = _pack_lang(lang)
    if not pl:
        return None
    var ps = _pack_script(script)
    if not ps:
        return None
    var k = (pl.value() << 8) | ps.value()
    var i = _search(ls_keys(), k)
    if i < 0:
        return None
    return _unpack_region(ls_region()[i])


def get_sr(script: Script, region: Region) -> Optional[Lang]:
    var ps = _pack_script(script)
    if not ps:
        return None
    var pr = _pack_region(region)
    if not pr:
        return None
    var k = (ps.value() << 16) | pr.value()
    var i = _search(sr_keys(), k)
    if i < 0:
        return None
    return _unpack_lang(sr_lang()[i])


def get_s(script: Script) -> Optional[LangRegion]:
    var ps = _pack_script(script)
    if not ps:
        return None
    var i = _search(s_keys(), ps.value())
    if i < 0:
        return None
    return LangRegion(_unpack_lang(s_lang()[i]), _unpack_region(s_region()[i]))


def get_r(region: Region) -> Optional[LangScript]:
    var pr = _pack_region(region)
    if not pr:
        return None
    var i = _search(r_keys(), pr.value())
    if i < 0:
        return None
    return LangScript(_unpack_lang(r_lang()[i]), Script(scripts()[r_script()[i]]))


def maximize(lang: Lang, script_in: Optional[Script], region_in: Optional[Region]) -> Maximized:
    """Applies the UTS #35 Add Likely Subtags algorithm, matching CLDR `maximize`."""
    var script = script_in.copy()
    var region = region_in.copy()
    if script and script.value().text == "Zzzz":
        script = None
    if region and region.value().text == "ZZ":
        region = None
    var is_und = lang.text == "und"
    if not is_und and script and region:
        return Maximized(lang.copy(), script^, region^)
    if not is_und:
        if region:
            var s = get_lr(lang, region.value())
            if s:
                return Maximized(lang.copy(), s^, region^)
        if script:
            var r = get_ls(lang, script.value())
            if r:
                return Maximized(lang.copy(), script^, r^)
        var sr = get_l(lang)
        if sr:
            var v = sr.value().copy()
            var out_script = script.copy() if script else Optional[Script](v.script.copy())
            var out_region = region.copy() if region else Optional[Region](v.region.copy())
            return Maximized(lang.copy(), out_script^, out_region^)
        return Maximized(lang.copy(), script^, region^)
    if script:
        var s = script.value().copy()
        if region:
            var r = region.value().copy()
            var l = get_sr(s, r)
            if not l and s.text == "Latn" and r.text == "US":
                l = Optional[Lang](Lang("en"))
            if l:
                return Maximized(l.value().copy(), script^, region^)
        var lr = get_s(s)
        if not lr and s.text == "Latn":
            lr = Optional[LangRegion](LangRegion(Lang("en"), Region("US")))
        if lr:
            var v = lr.value().copy()
            var out_region = region.copy() if region else Optional[Region](v.region.copy())
            return Maximized(v.lang.copy(), script^, out_region^)
    if region:
        var r = region.value().copy()
        var ls = get_r(r)
        if not ls and r.text == "US":
            ls = Optional[LangScript](LangScript(Lang("en"), Script("Latn")))
        if ls:
            var v = ls.value().copy()
            var out_script = script.copy() if script else Optional[Script](v.script.copy())
            return Maximized(v.lang.copy(), out_script^, region^)
    return Maximized(lang.copy(), script^, region^)
