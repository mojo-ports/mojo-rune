# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-kit-core/src/syntax/paths.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Compile-time source tables of Desktop's language-from-filename lookup (`lang_for_path`).

The Rust original packs its key tables at compile time. This port keeps the same pools, offsets and
index arrays and packs the front-coded key tables at run time (paths.mojo, `pack_front_coded`).
"""

def path_keys_pool() -> String:
    return "1cAppraisalsBUCKBUILDBerksfileBrewfileCMakeLists.txtCODEOWNERSCOMMIT_EDITMSGCapfileDangerfileDockerfileGemfileGuardfileMakefilePPACKAGERRakefileThorfileTiltfileVagrantfileWORKSPACEabapadaadbadoadocadsaplapplescriptaraarbasasciidocasmastroawkbalbasbashbatbazelbebeancountbibbicepblade.phpbslbuilderbxlbzlbzlmodccairocblcccdccfgcjsclclarcljcljccljsclscmakecmdcobcobolcoffeecomponent.htmlcomponent.tsconfconfigcppcqlcrcscshtmlcsscsvctscuecxxcypcypherddartdaxdesktopdevicediffdmdodockerfiledtaedgeelelmenverberlexexsff03f08f18f77f90f95featurefishfnlforfragfsfsifsxftlfxgdgdshadergemspecgit-rebase-todogjsgleamglslgnuplotgogpgqlgraphqlgroovygsgtsgvyhhackhamlhandlebarshbshclhhhjsonhlslhpphrlhshtaccesshtmhtmlhttphxhxmlhyimbainij2jadejavajbuilderjinjajinja2jisonjljsjsonjson5jsoncjsonljsonnetjssmjsxkqlktktsleanlesslhslibsonnetliquidlisplitllloglogolspltxlualuaummakefilemarkdownmarkomatmdmdcmdxmediawikimermaidmipsmjsmkmlmlimllmlymmmmdmojomovemtsnarnbnfnimnimblenimsnixnuodinpp6paspatchpcssphpphtmlplpl6plspltpmpopodspecpolarpotpotxpppqpqmprismapropropertiesprotops1psd1psm1pugpurspypyipywqlqmlqmldirqssrrablrakerakurazorrbrbwregregexrelresrestrktrktlrqrsrstrussassassscscalascmscptscsssdblserviceshshadershadergraphskysldsocketsolsoysparqlsplsqlssststarstystylstylussvsveltesvhswiftttalontasltcltempltextftfvarstimertomltrestriggertstsptsvtsxttltwigtypvvalavapivbvbsvertvhvhdvhdlvimvine.tsvuevvvywasmwatwgslwikiwitwlwyxmlxslxsltyamlymlzigzszsh🔥"


def path_key_offs() -> List[Int]:
    return [0, 2, 12, 16, 21, 30, 38, 52, 62, 76, 83, 93, 103, 110, 119, 127, 128, 135, 136, 144, 152, 160, 171, 180, 184, 187, 190, 193, 197, 200, 203, 214, 217, 220, 222, 230, 233, 238, 241, 244, 247, 251, 254, 259, 261, 270, 273, 278, 287, 290, 297, 300, 303, 309, 310, 315, 318, 320, 323, 326, 329, 331, 335, 338, 342, 346, 349, 354, 357, 360, 365, 371, 385, 397, 401, 407, 410, 413, 415, 417, 423, 426, 429, 432, 435, 438, 441, 447, 448, 452, 455, 462, 468, 472, 474, 476, 486, 489, 493, 495, 498, 501, 504, 507, 509, 512, 513, 516, 519, 522, 525, 528, 531, 538, 542, 545, 548, 552, 554, 557, 560, 563, 565, 567, 575, 582, 597, 600, 605, 609, 616, 618, 620, 623, 630, 636, 638, 641, 644, 645, 649, 653, 663, 666, 669, 671, 676, 680, 683, 686, 688, 696, 699, 703, 707, 709, 713, 715, 719, 722, 724, 728, 732, 740, 745, 751, 756, 758, 760, 764, 769, 774, 779, 786, 790, 793, 796, 798, 801, 805, 809, 812, 821, 827, 831, 834, 836, 839, 843, 846, 849, 852, 856, 857, 865, 873, 878, 881, 883, 886, 889, 898, 905, 909, 912, 914, 916, 919, 922, 925, 927, 930, 934, 938, 941, 944, 946, 948, 951, 957, 961, 964, 966, 970, 971, 973, 976, 981, 985, 988, 993, 995, 998, 1001, 1004, 1006, 1008, 1015, 1020, 1023, 1027, 1029, 1031, 1034, 1040, 1043, 1053, 1058, 1061, 1065, 1069, 1072, 1076, 1078, 1081, 1084, 1086, 1089, 1095, 1098, 1099, 1103, 1107, 1111, 1116, 1118, 1121, 1124, 1129, 1132, 1135, 1139, 1142, 1146, 1148, 1150, 1153, 1155, 1156, 1159, 1163, 1165, 1170, 1173, 1177, 1181, 1185, 1192, 1194, 1200, 1211, 1214, 1217, 1223, 1226, 1229, 1235, 1238, 1241, 1243, 1245, 1249, 1252, 1256, 1262, 1264, 1270, 1273, 1278, 1279, 1284, 1288, 1291, 1296, 1299, 1301, 1307, 1312, 1316, 1320, 1327, 1329, 1332, 1335, 1338, 1341, 1345, 1348, 1349, 1353, 1357, 1359, 1362, 1366, 1368, 1371, 1375, 1378, 1385, 1388, 1390, 1392, 1396, 1399, 1403, 1407, 1410, 1412, 1414, 1417, 1420, 1424, 1428, 1431, 1434, 1436, 1439, 1443]


def path_vals_pool() -> String:
    return "abapadaangular-htmlangular-tsaplapplescriptasmastroawkballerinabeancountberrybicepbladebslccadencecairoclojurecmakecmdcobolcodeqlcoffeecommon-lispcppcsharpcsscuecypherddartdaxdiffdockerfiledream-makerelixirelmemacs-lisperberlangf03f08f77fishfluentfortran-fixed-formfortran-free-formfsharpgdresourcegdscriptgdshadergit-commitgit-rebasegleamglimmer-jsglimmer-tsglslgnuplotgographqlgroovyhackhamlhandlebarshaskellhaxehclhjsonhlslhtmlimbajavajavascriptjinjajsonjson5jsoncjsonljsonnetjsxjuliakotlinktskustoleanlessliquidlispllvmlualuaumakefilemarkdownmarkomatlabmdxmermaidmovenimnixnushellobjective-cppocamlodinpascalperlphppowerquerypowershellprismaprotobufpugpythonqmlrrakurazorregexprubyrustsassassscalaschemescsssdblshaderlabshellscriptsmalltalksoliditysparqlsplunksqlstylussvelteswifttalonscripttcltempltextftfvarstomltsxturtletwigtypescripttypstvvbverilogvhdlvimlvuewasmwgslwitwolframxmlyamlymlzenscriptzigzsh"


def path_val_offs() -> List[Int]:
    return [0, 0, 4, 7, 19, 29, 32, 43, 46, 51, 54, 63, 72, 77, 82, 87, 90, 91, 98, 103, 110, 115, 118, 123, 129, 135, 146, 149, 155, 158, 161, 167, 168, 172, 175, 179, 189, 200, 206, 209, 219, 222, 228, 231, 234, 237, 241, 247, 265, 282, 288, 298, 306, 314, 324, 334, 339, 349, 359, 363, 370, 372, 379, 385, 389, 393, 403, 410, 414, 417, 422, 426, 430, 434, 438, 448, 453, 457, 462, 467, 472, 479, 482, 487, 493, 496, 501, 505, 509, 515, 519, 523, 526, 530, 538, 546, 551, 557, 560, 567, 571, 574, 577, 584, 597, 602, 606, 612, 616, 619, 629, 639, 645, 653, 656, 662, 665, 666, 670, 675, 681, 685, 689, 692, 696, 701, 707, 711, 715, 724, 735, 744, 752, 758, 764, 767, 773, 779, 784, 795, 798, 803, 806, 808, 814, 818, 821, 827, 831, 841, 846, 847, 849, 856, 860, 864, 867, 871, 875, 878, 885, 888, 892, 895, 904, 907, 910]


def path_val_ids() -> List[Int]:
    return [15, 120, 114, 114, 120, 120, 20, 0, 53, 120, 120, 35, 120, 120, 93, 0, 114, 116, 120, 120, 114, 120, 114, 1, 2, 2, 0, 0, 2, 5, 6, 63, 120, 0, 0, 7, 8, 9, 10, 0, 165, 21, 114, 12, 11, 0, 13, 14, 15, 120, 114, 114, 114, 16, 18, 22, 26, 17, 0, 74, 89, 25, 19, 19, 19, 141, 20, 21, 22, 22, 24, 3, 4, 0, 0, 26, 30, 120, 27, 118, 28, 0, 148, 29, 26, 0, 30, 31, 32, 33, 0, 0, 34, 36, 0, 35, 0, 14, 39, 38, 0, 40, 41, 37, 37, 47, 42, 43, 48, 44, 48, 48, 0, 45, 19, 47, 58, 49, 49, 49, 46, 70, 51, 52, 120, 54, 56, 55, 58, 59, 60, 59, 61, 61, 62, 0, 57, 62, 103, 63, 64, 65, 65, 68, 26, 69, 70, 26, 41, 66, 0, 71, 71, 0, 67, 129, 19, 72, 0, 75, 113, 73, 120, 75, 75, 0, 82, 74, 76, 77, 78, 79, 80, 0, 81, 85, 83, 84, 86, 87, 66, 80, 88, 89, 148, 90, 0, 0, 89, 141, 91, 92, 0, 93, 94, 95, 96, 94, 0, 97, 0, 98, 7, 74, 93, 104, 104, 104, 104, 103, 98, 114, 99, 148, 0, 0, 62, 100, 100, 100, 101, 102, 105, 106, 117, 106, 34, 28, 108, 108, 0, 117, 0, 0, 107, 0, 120, 0, 0, 0, 0, 109, 0, 111, 0, 0, 112, 110, 110, 110, 113, 0, 114, 114, 114, 23, 115, 0, 28, 116, 120, 120, 117, 118, 120, 120, 0, 119, 0, 50, 0, 25, 25, 132, 121, 0, 120, 0, 122, 123, 124, 124, 125, 6, 126, 127, 0, 165, 128, 0, 114, 125, 0, 131, 0, 132, 133, 134, 125, 130, 114, 141, 135, 135, 152, 136, 152, 137, 107, 138, 0, 139, 140, 141, 142, 143, 0, 144, 50, 0, 148, 148, 0, 145, 146, 147, 149, 150, 27, 0, 151, 151, 58, 0, 153, 153, 154, 148, 155, 0, 114, 156, 156, 157, 0, 158, 159, 0, 160, 160, 160, 161, 162, 164, 163, 165, 114]


def non_code_pool() -> String:
    return "7zaaacadocaiapkarrowascasciidocaviavifavrobakbibbinbmpbz2cercfgchangelogcitationclassconfconfigcopyingcrtcsvdatdbdebderdesktopdevicedistdlldmgdocdockerignoredocxds_storedtadylibeditorconfigemlenveotepsepuberreslintignoreexampleexefeatherfeatureflacgifgitattributesgitignoregitkeepgitmodulesgpggzhtaccesshttpicnsicoignoreiniipaisojarjpegjpgkeyliblicenselocallocklockbloglogslz4m4am4vmailmapmanmboxmdcmediawikimkvmovmp3mp4msinewsnoticenpmignoreoobjoggoldopusorcorgorigotfoutp12parquetpatentspathpdfpempfxpkgplainplistpngpopodpotpotxpptpptxprettierignorepropertiespspsdpsvpubpycpydpyoqmldirrarreadmeregrejrestrlibrmetarpmrstrtfsampleservicesha256sha512sigsnapsosocketsqlitesqlite3srtssvsumswoswptartargettemptexitexttgztiftifftimertmptodotsvttftxtvttwarwavwebmwebpwhlwikiwoffwoff2xlsxlsxxzzipzst"


def non_code_offs() -> List[Int]:
    return [0, 2, 3, 6, 10, 12, 15, 20, 23, 31, 34, 38, 42, 45, 48, 51, 54, 57, 60, 63, 72, 80, 85, 89, 95, 102, 105, 108, 111, 113, 116, 119, 126, 132, 136, 139, 142, 145, 157, 161, 169, 172, 177, 189, 192, 195, 198, 201, 205, 208, 220, 227, 230, 237, 244, 248, 251, 264, 273, 280, 290, 293, 295, 303, 307, 311, 314, 320, 323, 326, 329, 332, 336, 339, 342, 345, 352, 357, 361, 366, 369, 373, 376, 379, 382, 389, 392, 396, 399, 408, 411, 414, 417, 420, 423, 427, 433, 442, 443, 446, 449, 452, 456, 459, 462, 466, 469, 472, 475, 482, 489, 493, 496, 499, 502, 505, 510, 515, 518, 520, 523, 526, 530, 533, 537, 551, 561, 563, 566, 569, 572, 575, 578, 581, 587, 590, 596, 599, 602, 606, 610, 615, 618, 621, 624, 630, 637, 643, 649, 652, 656, 658, 664, 670, 677, 680, 683, 686, 689, 692, 695, 701, 705, 709, 713, 716, 719, 723, 728, 731, 735, 738, 741, 744, 747, 750, 753, 757, 761, 764, 768, 772, 777, 780, 784, 786, 789, 792]



# Rust `const` sizes from paths.rs.
comptime KEY_BLOCK_SIZE = 32
comptime KEY_SUFFIX_ESCAPE = 0x0F
comptime MAX_KEY_LEN = 32
comptime VAL_BLOCK_SIZE = 16
comptime PATH_COUNT = 357
comptime PATH_UPPER_START = 1
comptime PATH_UPPER_END = 23
comptime PATH_VAL_COUNT = 166
comptime PATH_VAL_NONZERO = 165
comptime NON_CODE_COUNT = 187


def _to_bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def _bytes_to_string(b: List[UInt8]) -> String:
    return String(unsafe_from_utf8=b)


def _take(b: List[UInt8], n: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(n):
        out.append(b[i])
    return out^


def _zeros() -> List[UInt8]:
    var out = List[UInt8]()
    for _ in range(MAX_KEY_LEN):
        out.append(0)
    return out^


def _ascii_lower(b: UInt8) -> UInt8:
    if b >= 65 and b <= 90:
        return b + 32
    return b


def _cmp_bytes(a: List[UInt8], an: Int, b: List[UInt8], bn: Int) -> Int:
    """Lexicographic compare of `a[:an]` with `b[:bn]` (Rust slice `cmp`): -1, 0 or 1."""
    var n = min(an, bn)
    for i in range(n):
        if a[i] != b[i]:
            if a[i] < b[i]:
                return -1
            return 1
    if an < bn:
        return -1
    if an > bn:
        return 1
    return 0


def _eq_ignore_ascii_case(a: List[UInt8], an: Int, b: List[UInt8], bn: Int) -> Bool:
    if an != bn:
        return False
    for i in range(an):
        if _ascii_lower(a[i]) != _ascii_lower(b[i]):
            return False
    return True


def _eq_ignore_ascii_case_str(a: List[UInt8], b: String) -> Bool:
    var bb = _to_bytes(b)
    return _eq_ignore_ascii_case(a, len(a), bb, len(bb))


def _shared_prefix_len(
    pool: List[UInt8], prev_start: Int, prev_end: Int, start: Int, end: Int
) -> Int:
    var prev_len = prev_end - prev_start
    var length = end - start
    var lim = min(prev_len, length)
    var shared = 0
    while shared < lim and pool[prev_start + shared] == pool[start + shared]:
        shared += 1
    if shared > 15:
        shared = 15
    return shared


struct FrontCoded(Copyable, Movable):
    """Port of Rust `FrontCodedRef` over owned lists: 32-entry restart blocks, `(shared << 4) | (suffix_len - 1)`
    headers, and a low nibble `0x0F` escaping `suffix_len >= 16` to a leading length byte."""

    var headers: List[UInt8]
    var suffixes: List[UInt8]
    var block_offs: List[Int]

    def __init__(out self, var headers: List[UInt8], var suffixes: List[UInt8], var block_offs: List[Int]):
        self.headers = headers^
        self.suffixes = suffixes^
        self.block_offs = block_offs^

    def decode_span(self, idx: Int, pos: Int) -> Tuple[Int, Int, Int]:
        """(shared, suffix_len, suffix_start) of entry `idx` whose payload begins at `pos`."""
        var hdr = Int(self.headers[idx])
        var shared = hdr >> 4
        var low = hdr & KEY_SUFFIX_ESCAPE
        if low == KEY_SUFFIX_ESCAPE:
            return (shared, Int(self.suffixes[pos]), pos + 1)
        return (shared, low + 1, pos)

    def block_first(self, block: Int) -> List[UInt8]:
        var idx = block * KEY_BLOCK_SIZE
        var pos = self.block_offs[block]
        var span = self.decode_span(idx, pos)
        var out = List[UInt8]()
        for k in range(span[1]):
            out.append(self.suffixes[span[2] + k])
        return out^

    def find(self, needle: List[UInt8]) -> Int:
        """Index of `needle` in the table, or -1."""
        var nlen = len(needle)
        if nlen == 0 or nlen > MAX_KEY_LEN:
            return -1
        var lo = 0
        var hi = len(self.block_offs)
        while lo < hi:
            var mid = lo + (hi - lo) // 2
            var first = self.block_first(mid)
            var c = _cmp_bytes(first, len(first), needle, nlen)
            if c < 0:
                lo = mid + 1
            elif c > 0:
                hi = mid
            else:
                return mid * KEY_BLOCK_SIZE
        if lo == 0:
            return -1
        var block = lo - 1
        var start_idx = block * KEY_BLOCK_SIZE
        var end_idx = min(start_idx + KEY_BLOCK_SIZE, len(self.headers))
        var pos = self.block_offs[block]
        var buf = _zeros()
        var first = self.decode_span(start_idx, pos)
        for k in range(first[1]):
            buf[k] = self.suffixes[first[2] + k]
        pos = first[2] + first[1]
        for idx in range(start_idx + 1, end_idx):
            var span = self.decode_span(idx, pos)
            var shared = span[0]
            var suffix_len = span[1]
            var suffix_start = span[2]
            var suffix_end = suffix_start + suffix_len
            var ln = shared + suffix_len
            for k in range(suffix_len):
                buf[shared + k] = self.suffixes[suffix_start + k]
            pos = suffix_end
            var c = _cmp_bytes(buf, ln, needle, nlen)
            if c < 0:
                continue
            if c > 0:
                return -1
            return idx
        return -1

    def find_ascii_lower(self, raw: List[UInt8]) -> Int:
        var n = len(raw)
        if n == 0 or n > MAX_KEY_LEN:
            return -1
        var lower = List[UInt8]()
        for b in raw:
            lower.append(_ascii_lower(b))
        return self.find(lower)

    def decode_at(self, target: Int, mut buf: List[UInt8]) -> Int:
        """Writes entry `target` into `buf` (test helper) and returns its length."""
        var block = target // KEY_BLOCK_SIZE
        var start_idx = block * KEY_BLOCK_SIZE
        var pos = self.block_offs[block]
        var ln = 0
        for idx in range(start_idx, target + 1):
            var span = self.decode_span(idx, pos)
            var shared = span[0]
            var suffix_len = span[1]
            var suffix_start = span[2]
            var suffix_end = suffix_start + suffix_len
            ln = shared + suffix_len
            for k in range(suffix_len):
                buf[shared + k] = self.suffixes[suffix_start + k]
            pos = suffix_end
        return ln


def front_coded_suffix_len(pool: List[UInt8], offs: List[Int], count: Int) -> Int:
    """Total suffix bytes that `pack_front_coded` emits (Rust `front_coded_suffix_len`)."""
    return len(pack_front_coded(pool, offs, count).suffixes)


def pack_front_coded(pool: List[UInt8], offs: List[Int], count: Int) -> FrontCoded:
    """Port of Rust `pack_front_coded`: strictly sorted pool entries `pool[offs[i]:offs[i+1]]` packed
    into headers, suffix bytes and restart-block offsets."""
    var headers = List[UInt8]()
    var suffixes = List[UInt8]()
    var block_offs = List[Int]()
    var prev_start = 0
    var prev_end = 0
    for i in range(count):
        var start = offs[i]
        var end = offs[i + 1]
        var length = end - start
        var shared = 0
        if i % KEY_BLOCK_SIZE == 0:
            block_offs.append(len(suffixes))
        else:
            shared = _shared_prefix_len(pool, prev_start, prev_end, start, end)
        var suffix_len = length - shared
        var low = suffix_len - 1
        if suffix_len >= 16:
            suffixes.append(UInt8(suffix_len))
            low = KEY_SUFFIX_ESCAPE
        headers.append(UInt8((shared << 4) | low))
        for k in range(suffix_len):
            suffixes.append(pool[start + shared + k])
        prev_start = start
        prev_end = end
    return FrontCoded(headers^, suffixes^, block_offs^)


struct ValIndex(Copyable, Movable):
    """Port of Rust `PackedValIndex`: value lengths plus restart-block start offsets."""

    var block_offs: List[Int]
    var lens: List[Int]

    def __init__(out self, var block_offs: List[Int], var lens: List[Int]):
        self.block_offs = block_offs^
        self.lens = lens^


def pack_val_index(offs: List[Int], m: Int) -> ValIndex:
    """`offs` has `m + 2` entries; value id 0 is the empty sentinel (Rust `pack_val_index`)."""
    var block_offs = List[Int]()
    var lens = List[Int]()
    for i in range(m):
        var start = offs[i + 1]
        var end = offs[i + 2]
        if i % VAL_BLOCK_SIZE == 0:
            block_offs.append(start)
        lens.append(end - start)
    return ValIndex(block_offs^, lens^)


def path_keys() -> FrontCoded:
    return pack_front_coded(_to_bytes(path_keys_pool()), path_key_offs(), PATH_COUNT)


def non_code_keys() -> FrontCoded:
    return pack_front_coded(_to_bytes(non_code_pool()), non_code_offs(), NON_CODE_COUNT)


def non_code_extensions() -> List[String]:
    """Test helper: every non-code extension in table order."""
    var table = non_code_keys()
    var buf = _zeros()
    var out = List[String]()
    for idx in range(NON_CODE_COUNT):
        var ln = table.decode_at(idx, buf)
        out.append(_bytes_to_string(_take(buf, ln)))
    return out^


def val_by_id(val_id: Int) -> String:
    if val_id == 0:
        return String("")
    var slot = val_id - 1
    var block = slot // VAL_BLOCK_SIZE
    var vi = pack_val_index(path_val_offs(), PATH_VAL_NONZERO)
    var start = vi.block_offs[block]
    var i = block * VAL_BLOCK_SIZE
    while i < slot:
        start += vi.lens[i]
        i += 1
    var length = vi.lens[slot]
    var pool = path_vals_pool()
    return String(pool[byte=start : start + length])


def path_val(idx: Int) -> String:
    return val_by_id(path_val_ids()[idx])


def _find_upper_ignore_ascii_case(name: List[UInt8]) -> Int:
    var n = len(name)
    if n <= 1 or n > MAX_KEY_LEN:
        return -1
    var table = path_keys()
    var pos = table.block_offs[0]
    var buf = _zeros()
    for idx in range(PATH_UPPER_END):
        var span = table.decode_span(idx, pos)
        var shared = span[0]
        var suffix_len = span[1]
        var suffix_start = span[2]
        var suffix_end = suffix_start + suffix_len
        var ln = shared + suffix_len
        for k in range(suffix_len):
            buf[shared + k] = table.suffixes[suffix_start + k]
        pos = suffix_end
        if idx >= PATH_UPPER_START and ln > 1 and _eq_ignore_ascii_case(buf, ln, name, n):
            return idx
    return -1


def _lookup_name_bytes(name: List[UInt8]) -> Int:
    var idx = path_keys().find(name)
    if idx >= 0:
        return idx
    return _find_upper_ignore_ascii_case(name)


def lookup_name(name: String) -> Optional[String]:
    var idx = _lookup_name_bytes(_to_bytes(name))
    if idx < 0:
        return None
    return path_val(idx)


def lookup_lower(key: String) -> Optional[String]:
    var idx = path_keys().find_ascii_lower(_to_bytes(key))
    if idx < 0:
        return None
    return path_val(idx)


def dedicated_lang_for_ext(ext: String) -> Optional[String]:
    """Highlights' dedicated lexer name for `ext` (Rust `Lang::from_name`, then `name()` unless PLAIN).
    Disabled ids match rune-highlights' DISABLED_LANG_IDS (asciidoc, imba, marko, rst)."""
    var id = lookup_lang_alias(ext)
    if id < 0:
        return None
    if id == 9 or id == 80 or id == 105 or id == 143:
        return None
    if id == 0:
        return None
    return lang_name_of_id(id)


def lookup_lang_alias(name: String) -> Int:
    """Lexer id of a language name or alias, ignoring ASCII case; -1 when none (Rust
    `lookup_alias_ignore_ascii_case`)."""
    var needle = _to_bytes(name)
    var n = len(needle)
    if n == 0:
        return -1
    for i in range(n):
        needle[i] = _ascii_lower(needle[i])
    var pool = _to_bytes(lang_alias_pool())
    var offs = lang_alias_offs()
    var ids = lang_alias_ids()
    for i in range(len(ids)):
        var start = offs[i]
        var end = offs[i + 1]
        if end - start != n:
            continue
        var same = True
        for k in range(n):
            if pool[start + k] != needle[k]:
                same = False
                break
        if same:
            return ids[i]
    return -1


def lang_name_of_id(id: Int) -> String:
    """Canonical name of lexer `id` (Rust `langs::name`)."""
    var idx = lang_name_alias_idx()[id]
    var offs = lang_alias_offs()
    var pool = lang_alias_pool()
    return String(pool[byte=offs[idx] : offs[idx + 1]])


def _is_prose_stem(stem: List[UInt8]) -> Bool:
    return _eq_ignore_ascii_case_str(stem, "license") or _eq_ignore_ascii_case_str(stem, "copying")


def is_code_extension(ext: List[UInt8]) -> Bool:
    var n = len(ext)
    if n == 0 or ext[n - 1] == 126:
        return False
    var all_digits = True
    for b in ext:
        if b < 48 or b > 57:
            all_digits = False
            break
    if all_digits:
        return False
    return non_code_keys().find_ascii_lower(ext) < 0


def lang_for_path(path: String) -> Optional[String]:
    """The Highlights language name for the file at `path` (`/` or `\\` separated), as Rust `lang_for_path`."""
    var bytes = _to_bytes(path)
    var start = 0
    for i in range(len(bytes)):
        if bytes[i] == 47 or bytes[i] == 92:
            start = i + 1
    var name = List[UInt8]()
    for i in range(start, len(bytes)):
        name.append(bytes[i])
    var nlen = len(name)
    if nlen == 0:
        return None
    if nlen >= 5 and _eq_ignore_ascii_case_str(_take(name, 5), ".env."):
        return None
    var found = _lookup_name_bytes(name)
    if found >= 0:
        var fv = path_val(found)
        if fv.byte_length() == 0:
            return None
        return fv
    var trim = 0
    if name[0] == 46:
        trim = 1
    var dot = -1
    for i in range(trim, nlen):
        if name[i] == 46:
            dot = i
            break
    if dot < 0:
        return None
    var stem = List[UInt8]()
    for i in range(trim, dot):
        stem.append(name[i])
    var rest = List[UInt8]()
    for i in range(dot + 1, nlen):
        rest.append(name[i])
    if len(stem) == 0:
        return None
    var rest_dot = -1
    for i in range(len(rest)):
        if rest[i] == 46:
            rest_dot = i
    if rest_dot >= 0:
        var rest_hit = path_keys().find_ascii_lower(rest)
        if rest_hit >= 0:
            var rv = path_val(rest_hit)
            if rv.byte_length() > 0:
                return rv
    var ext = List[UInt8]()
    for i in range(rest_dot + 1, len(rest)):
        ext.append(rest[i])
    var ext_hit = path_keys().find_ascii_lower(ext)
    if ext_hit >= 0:
        var ev = path_val(ext_hit)
        if ev.byte_length() > 0:
            return ev
    else:
        if is_code_extension(ext):
            var dedicated = dedicated_lang_for_ext(_bytes_to_string(ext))
            if dedicated:
                return dedicated.value()
    if not _is_prose_stem(stem) and is_code_extension(ext):
        return String("auto")
    return None


# Alias table of crates/rune-highlights/src/langs.rs (copied here: rune_highlights/langs.mojo does not
# compile under Mojo 1.3 yet, String slicing at its line 79). Sorted alias pool, offsets and lexer ids.
def lang_alias_pool() -> String:
    return "1c1c-queryabapactionscriptactionscript-3adaadbadocadsahkahk1ahk2angular-htmlangular-tsapacheapacheconfapexaplapplescriptaraas3asciidocasmassemblyastroautohotkeyawkbalballerinabashbatbatchbatchfilebebeancountberrybibbibtexbicepbirdbird2bladebslcc#c++c3cadencecairocblcccdcchapelchplcjsclclaritycljcljccljsclojurecmakecmdcobcobolcodeownerscodeqlcoffeecoffeescriptcommon-lispcompconsolecontainerfilecoqcppcqlcrystalcscsharpcshtmlcsscsvctscucucumbercudacuecuhcxxcypherddartdaxdelphidesktopdiffdmdockerdockerfiledosdotenvdpkdprdream-makeredgeednelelispelixirelmemacs-lispenverberlerlangexexsff#f03f08f18f77f90f95featurefennelfishfluentforfortranfortran-fixed-formfortran-free-formfragfsfsharpfsifsxftlgdgdresourcegdscriptgdshadergdshaderincgeniegeomgherkingit-commitgit-rebasegjsgleamglimmer-jsglimmer-tsglslgngnuplotgogodot-resourcegodot-shadergolanggpgqlgradlegraphqlgroovygroqgshgtsgvygyhhackhamlhandlebarshaskellhaxehbshclhhhjsonhlslhpphrlhshtaccesshtmhtmlhtml-derivativehttphurlhxhxmlhxxhyimbainij2jadejavajavascriptjinjajinja2jljsjsonjson5jsoncjsonljsonnetjsxjuliajustjustfilekdlkotlinkqlktktskustolatexleanlean4lesslibsonnetliquidlisplitllvmloglprlsplualuaummakemakefilemarkdownmarkomathematicamatlabmbtmbtimdmdcmdxmediawikimermaidmipsmipsasmmjsmkmlmlimmmmdmojomoonbitmovemtsmustachenextflownextflow-groovynfnginxnimnixnshnsinsisnunushellobjcobjcppobject-pascalobjective-cobjective-cppobjectivecobjectpascalocamloctaveodinopenscadorgpaspascalpatchperlperl6phppklplplainplaintextplsqlpmpopostcsspotpotxpowerquerypowershellpppqprismaprologpromqlpropertiesprotoprotobufpsps1psd1psm1pugpuppetpurescriptpwshpypythonqlqmlqmldirqssrracketrakurazorrbrbsregregexregexprestructuredtextriscvrktrocqronrosmsgrsrscriptrstrubyruby-signaturerustssassasssbtscscadscalaschemescmscsssdblshshadershaderlabshellshellscriptshellsessionsmalltalksmithysolsoliditysparqlsplsplunksqlssh-configststatastylstylussurqlsurrealqlsvsveltesvgsvhswiftsystem-verilogsystemdsystemverilogtalontalonscripttcltemplterraformtextexttftfvarstomltreststs-tagstscntsptsrxtsvtsxttlturtletwigtxttyptypescripttypespectypstvvalavbvbavbnetvbscriptverilogvertvhdvhdlvimvimlvimscriptvuevue-htmlvue-vinevyvyperwasmwatwgslwikiwikitextwitwlwolframxmlxsdxslxsltyamlymlzenscriptzigzonzszsh"


def lang_alias_offs() -> List[Int]:
    return [0, 2, 10, 14, 26, 40, 43, 46, 50, 53, 56, 60, 64, 76, 86, 92, 102, 106, 109, 120, 123, 126, 134, 137, 145, 150, 160, 163, 166, 175, 179, 182, 187, 196, 198, 207, 212, 215, 221, 226, 230, 235, 240, 243, 244, 246, 249, 251, 258, 263, 266, 268, 271, 277, 281, 284, 286, 293, 296, 300, 304, 311, 316, 319, 322, 327, 337, 343, 349, 361, 372, 376, 383, 396, 399, 402, 405, 412, 414, 420, 426, 429, 432, 435, 437, 445, 449, 452, 455, 458, 464, 465, 469, 472, 478, 485, 489, 491, 497, 507, 510, 516, 519, 522, 533, 537, 540, 542, 547, 553, 556, 566, 569, 572, 575, 581, 583, 586, 587, 589, 592, 595, 598, 601, 604, 607, 614, 620, 624, 630, 633, 640, 658, 675, 679, 681, 687, 690, 693, 696, 698, 708, 716, 724, 735, 740, 744, 751, 761, 771, 774, 779, 789, 799, 803, 805, 812, 814, 828, 840, 846, 848, 851, 857, 864, 870, 874, 877, 880, 883, 885, 886, 890, 894, 904, 911, 915, 918, 921, 923, 928, 932, 935, 938, 940, 948, 951, 955, 970, 974, 978, 980, 984, 987, 989, 993, 996, 998, 1002, 1006, 1016, 1021, 1027, 1029, 1031, 1035, 1040, 1045, 1050, 1057, 1060, 1065, 1069, 1077, 1080, 1086, 1089, 1091, 1094, 1099, 1104, 1108, 1113, 1117, 1126, 1132, 1136, 1139, 1143, 1146, 1149, 1152, 1155, 1159, 1160, 1164, 1172, 1180, 1185, 1196, 1202, 1205, 1209, 1211, 1214, 1217, 1226, 1233, 1237, 1244, 1247, 1249, 1251, 1254, 1256, 1259, 1263, 1270, 1274, 1277, 1285, 1293, 1308, 1310, 1315, 1318, 1321, 1324, 1327, 1331, 1333, 1340, 1344, 1350, 1363, 1374, 1387, 1397, 1409, 1414, 1420, 1424, 1432, 1435, 1438, 1444, 1449, 1453, 1458, 1461, 1464, 1466, 1471, 1480, 1485, 1487, 1489, 1496, 1499, 1503, 1513, 1523, 1525, 1527, 1533, 1539, 1545, 1555, 1560, 1568, 1570, 1573, 1577, 1581, 1584, 1590, 1600, 1604, 1606, 1612, 1614, 1617, 1623, 1626, 1627, 1633, 1637, 1642, 1644, 1647, 1650, 1655, 1661, 1677, 1682, 1685, 1689, 1692, 1698, 1700, 1707, 1710, 1714, 1728, 1732, 1733, 1736, 1740, 1743, 1745, 1749, 1754, 1760, 1763, 1767, 1771, 1773, 1779, 1788, 1793, 1804, 1816, 1825, 1831, 1834, 1842, 1848, 1851, 1857, 1860, 1870, 1872, 1877, 1881, 1887, 1892, 1901, 1903, 1909, 1912, 1915, 1920, 1934, 1941, 1954, 1959, 1970, 1973, 1978, 1987, 1990, 1994, 1996, 2002, 2006, 2010, 2012, 2019, 2023, 2026, 2030, 2033, 2036, 2039, 2045, 2049, 2052, 2055, 2065, 2073, 2078, 2079, 2083, 2085, 2088, 2093, 2101, 2108, 2112, 2115, 2119, 2122, 2126, 2135, 2138, 2146, 2154, 2156, 2161, 2165, 2168, 2172, 2176, 2184, 2187, 2189, 2196, 2199, 2202, 2205, 2209, 2213, 2216, 2225, 2228, 2231, 2233, 2236]


def lang_alias_ids() -> List[Int]:
    return [20, 150, 1, 174, 174, 2, 2, 9, 2, 3, 3, 3, 4, 174, 5, 5, 6, 7, 8, 70, 174, 9, 10, 10, 11, 3, 12, 13, 13, 152, 14, 14, 14, 16, 15, 16, 17, 17, 18, 111, 111, 19, 20, 21, 35, 34, 22, 23, 24, 28, 34, 23, 25, 25, 83, 32, 32, 26, 26, 26, 26, 27, 14, 28, 28, 29, 30, 31, 31, 32, 64, 152, 45, 33, 34, 40, 144, 35, 35, 139, 36, 37, 174, 38, 60, 38, 39, 38, 34, 40, 41, 42, 43, 121, 81, 44, 47, 45, 45, 14, 46, 121, 121, 47, 19, 26, 32, 32, 48, 49, 32, 46, 50, 51, 51, 48, 48, 54, 56, 55, 55, 55, 54, 55, 55, 60, 26, 52, 53, 54, 55, 54, 55, 64, 56, 56, 56, 56, 53, 58, 57, 58, 59, 59, 35, 64, 60, 44, 44, 62, 61, 62, 63, 64, 167, 65, 66, 57, 59, 66, 65, 67, 69, 67, 69, 68, 69, 63, 69, 69, 21, 70, 71, 72, 73, 74, 72, 167, 34, 75, 76, 34, 51, 73, 5, 77, 77, 77, 78, 79, 74, 152, 34, 26, 80, 81, 84, 133, 82, 83, 84, 84, 90, 83, 85, 86, 85, 87, 88, 89, 90, 91, 91, 92, 93, 94, 93, 93, 94, 95, 96, 96, 97, 88, 98, 32, 174, 99, 100, 121, 32, 101, 102, 116, 103, 103, 104, 105, 186, 106, 109, 109, 104, 104, 107, 184, 108, 10, 10, 83, 103, 117, 117, 116, 108, 135, 109, 110, 174, 72, 69, 69, 69, 111, 112, 113, 114, 114, 114, 115, 115, 116, 116, 121, 116, 116, 116, 121, 117, 106, 118, 119, 120, 121, 121, 44, 122, 138, 123, 124, 122, 0, 0, 125, 122, 126, 36, 126, 126, 127, 128, 121, 127, 129, 130, 131, 81, 132, 132, 128, 128, 128, 128, 133, 134, 73, 128, 135, 135, 30, 136, 5, 36, 137, 32, 138, 139, 144, 144, 140, 141, 141, 143, 10, 32, 33, 145, 142, 145, 137, 143, 144, 144, 145, 10, 146, 147, 148, 148, 119, 148, 32, 32, 149, 150, 152, 151, 151, 152, 152, 152, 153, 154, 155, 155, 156, 157, 157, 158, 5, 153, 159, 160, 160, 161, 161, 178, 162, 187, 178, 163, 178, 81, 178, 164, 164, 165, 166, 167, 95, 0, 167, 167, 168, 57, 174, 174, 57, 174, 169, 170, 171, 172, 172, 173, 0, 175, 174, 174, 175, 176, 35, 177, 177, 177, 177, 178, 64, 179, 179, 180, 180, 180, 181, 181, 174, 135, 135, 182, 182, 183, 184, 184, 185, 186, 186, 187, 187, 187, 187, 188, 188, 189, 190, 190, 189, 152]


def lang_name_alias_idx() -> List[Int]:
    return [291, 2, 5, 9, 12, 14, 16, 17, 18, 21, 22, 24, 26, 28, 30, 34, 35, 37, 38, 41, 42, 43, 46, 47, 48, 52, 60, 61, 64, 65, 66, 67, 69, 73, 74, 78, 80, 81, 85, 86, 89, 90, 91, 92, 95, 97, 100, 103, 108, 109, 112, 114, 127, 128, 131, 132, 135, 140, 141, 142, 146, 150, 151, 152, 153, 155, 156, 163, 165, 164, 171, 172, 173, 174, 175, 179, 180, 186, 188, 189, 194, 195, 198, 199, 200, 204, 205, 207, 208, 209, 210, 211, 213, 214, 218, 219, 220, 222, 224, 227, 228, 231, 232, 234, 236, 237, 239, 244, 246, 256, 257, 263, 264, 265, 268, 270, 274, 278, 280, 281, 282, 284, 286, 288, 289, 293, 295, 299, 300, 303, 304, 305, 307, 313, 314, 318, 320, 323, 325, 326, 329, 331, 337, 340, 341, 343, 345, 346, 350, 353, 354, 357, 359, 361, 362, 364, 365, 367, 368, 371, 373, 375, 377, 380, 385, 386, 387, 388, 393, 399, 400, 401, 403, 404, 407, 409, 410, 412, 416, 419, 421, 423, 428, 430, 432, 433, 435, 436, 440, 442, 443]

