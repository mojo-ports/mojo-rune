# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-highlights/src/auto.rs (KW_POOL, KW_OFFS_DATA and KwSet ranges)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Sorted keyword, builtin-type and directive sets for Lang::AUTO, as one pool with offsets.

Generated once from the Rust constants (values copied verbatim, each set checked sorted). Each set is
searched by binary search, as `KwSet::contains` does in Rust."""

@fieldwise_init
struct KwSet(Copyable, ImplicitlyCopyable):
    var start: Int
    var end: Int


@fieldwise_init
struct KeywordTable(Copyable):
    """The keyword pool (ASCII) and its offsets: word `i` is `pool[offs[i]:offs[i+1]]`."""

    var pool: List[UInt8]
    var offs: List[Int]

    def word_len(self, idx: Int) -> Int:
        return self.offs[idx + 1] - self.offs[idx]

    def word_cmp(self, idx: Int, b: List[UInt8], start: Int, end: Int) -> Int:
        """Byte-wise comparison of word `idx` with `b[start:end]`: -1, 0 or 1."""
        var s = self.offs[idx]
        var wl = self.offs[idx + 1] - s
        var n = min(wl, end - start)
        for k in range(n):
            var x = self.pool[s + k]
            var y = b[start + k]
            if x != y:
                return -1 if x < y else 1
        if wl == end - start:
            return 0
        return -1 if wl < end - start else 1

    def contains(self, set: KwSet, b: List[UInt8], start: Int, end: Int) -> Bool:
        """Whether `b[start:end]` is one of the words in `set` (binary search)."""
        var lo = set.start
        var hi = set.end
        while lo < hi:
            var mid = lo + (hi - lo) // 2
            var c = self.word_cmp(mid, b, start, end)
            if c < 0:
                lo = mid + 1
            elif c > 0:
                hi = mid
            else:
                return True
        return False

    def find(self, set: KwSet, b: List[UInt8], start: Int, end: Int) -> Int:
        """Index of `b[start:end]` in `set`, or `-1`."""
        var lo = set.start
        var hi = set.end
        while lo < hi:
            var mid = lo + (hi - lo) // 2
            var c = self.word_cmp(mid, b, start, end)
            if c < 0:
                lo = mid + 1
            elif c > 0:
                hi = mid
            else:
                return mid
        return -1



def plain_tags() -> KwSet:
    return KwSet(0, 23)


def control_keywords() -> KwSet:
    return KwSet(23, 57)


def builtin_constants() -> KwSet:
    return KwSet(57, 70)


def keywords() -> KwSet:
    return KwSet(70, 214)


def builtin_types() -> KwSet:
    return KwSet(214, 272)


def preproc_directives() -> KwSet:
    return KwSet(272, 306)


comptime KW_COUNT = 306


comptime KW_POOL = "adocansiasciiasciidocimbalogsmarkomathno-highlightnohighlightnoneoffoutputplainplaintextrawrestructuredtextrststderrstdoutterminaltexttxtawaitbreakcasecatchcontinuedefaultdeferdoelifelseerrdeferexceptfallthroughfinallyforgotohandleifloopmatchperformraiseresumereturnselectswitchthenthrowtryunlessuntilwhenwhileyieldErrFalseNoneOkSomeTruefalseiotanilnonenulltrueundefinedSelfabstractaliasalignasalignofandasasyncautobeginbit_setborrowedboxbychanclasscomptimeconceptconstconstexprcontextcratedatadefderivingdistinctdyneffectendensuresenumexportextendextendsexternfinalfnforallforeignfriendfromfunfuncfunctionglobalgohashaveimplimplementsimportininductiveinfixinitinlineinoutinstanceinterfaceinternalintoinvariantislemmaletlibrarylocalmacromodmodelmodulemovemutmutablenamespacenativenewnoinlinenotofopaqueopenoperatororoutoverrideownedpackageparallelprivprivateprocprotectedprotocolpubpublicpurerawreadonlyrecordrefregionregisterrequiresresourcescopedsealedselfsharedsizeofsorryspawnstaticstructstructuresubsupersyntaxtemplatetesttheoremthisthrowstotraittypetypedeftypenametypeofuncheckeduniformunionunsafeuseusingvalvarvariablevirtualvolatilewherewithworldxoranyb16b32b64b8boolbooleanbytecharcomplex128complex64cstringdoublef128f16f32f64floatfloat16float32float64i128i16i32i64i8intint16int32int64int8isizemat2mat3mat4natneverrawptrrunestrstringu128u16u32u64u8uintuint16uint32uint64uint8uintptrunknownusizevec2vec3vec4voidalignassertbounds_checkcaller_locationconfigdefineelifelseendiferrorextensionforce_inlineforce_no_inlineififdefifndefimportincludelineloadlocationno_bounds_checkoptional_okpackedpartialpragmaraw_unionshared_nilsimdsoatypeundefversionwarning"


def build_keyword_table() -> KeywordTable:
    """The keyword table (pool bytes and offsets) for Lang::AUTO lookups."""
    var pool = List[UInt8]()
    for c in KW_POOL.as_bytes():
        pool.append(c)
    var offs = List[Int]()
    var offs_lit: List[Int] = [
        0, 4, 8, 13, 21, 25, 29, 34, 38, 50, 61, 65, 68, 74, 79, 88,
        91, 107, 110, 116, 122, 130, 134, 137, 142, 147, 151, 156, 164, 171, 176, 178,
        182, 186, 194, 200, 211, 218, 221, 225, 231, 233, 237, 242, 249, 254, 260, 266,
        272, 278, 282, 287, 290, 296, 301, 305, 310, 315, 318, 323, 327, 329, 333, 337,
        342, 346, 349, 353, 357, 361, 370, 374, 382, 387, 394, 401, 404, 406, 411, 415,
        420, 427, 435, 438, 440, 444, 449, 457, 464, 469, 478, 485, 490, 494, 497, 505,
        513, 516, 522, 525, 532, 536, 542, 548, 555, 561, 566, 568, 574, 581, 587, 591,
        594, 598, 606, 612, 614, 617, 621, 625, 635, 641, 643, 652, 657, 661, 667, 672,
        680, 689, 697, 701, 710, 712, 717, 720, 727, 732, 737, 740, 745, 751, 755, 758,
        765, 774, 780, 783, 791, 794, 796, 802, 806, 814, 816, 819, 827, 832, 839, 847,
        851, 858, 862, 871, 879, 882, 888, 892, 895, 903, 909, 912, 918, 926, 934, 942,
        948, 954, 958, 964, 970, 975, 980, 986, 992, 1001, 1004, 1009, 1015, 1023, 1027, 1034,
        1038, 1044, 1046, 1051, 1055, 1062, 1070, 1076, 1085, 1092, 1097, 1103, 1106, 1111, 1114, 1117,
        1125, 1132, 1140, 1145, 1149, 1154, 1157, 1160, 1163, 1166, 1169, 1171, 1175, 1182, 1186, 1190,
        1200, 1209, 1216, 1222, 1226, 1229, 1232, 1235, 1240, 1247, 1254, 1261, 1265, 1268, 1271, 1274,
        1276, 1279, 1284, 1289, 1294, 1298, 1303, 1307, 1311, 1315, 1318, 1323, 1329, 1333, 1336, 1342,
        1346, 1349, 1352, 1355, 1357, 1361, 1367, 1373, 1379, 1384, 1391, 1398, 1403, 1407, 1411, 1415,
        1419, 1424, 1430, 1442, 1457, 1463, 1469, 1473, 1477, 1482, 1487, 1496, 1508, 1523, 1525, 1530,
        1536, 1542, 1549, 1553, 1557, 1565, 1580, 1591, 1597, 1604, 1610, 1619, 1629, 1633, 1636, 1640,
        1645, 1652, 1659,
    ]
    for v in offs_lit:
        offs.append(v)
    return KeywordTable(pool^, offs^)
