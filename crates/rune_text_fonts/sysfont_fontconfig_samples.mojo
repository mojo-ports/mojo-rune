# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/fontconfig_ffi/samples.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from rune_text_types.engine_types import ByteTag
from rune_text_types.tt_locale import Script


# Sorted four-byte ISO 15924 tags followed by the matching packed UTF-8 sample data.
comptime _SCRIPT_SAMPLE_TAGS = (
    "AdlmAghbAhomArabArmiArmnAvstBali" +
    "BamuBassBatkBengBhksBopoBrahBrai" +
    "BugiBuhdCakmCansCariChamCherChrs" +
    "CoptCpmnCprtCyrlDevaDiakDogrDsrt" +
    "DuplEgypElbaElymEthiGeorGlagGong" +
    "GonmGothGranGrekGujrGuruHangHani" +
    "HanoHatrHebrHiraHluwHmngHmnpHung" +
    "ItalJavaKaliKanaKawiKharKhmrKhoj" +
    "KitsKndaKthiLanaLaooLatnLepcLimb" +
    "LinaLinbLisuLyciLydiMahjMakaMand" +
    "ManiMarcMedfMendMercMeroMlymModi" +
    "MongMrooMteiMultMymrNagmNandNarb" +
    "NbatNewaNkooNshuOgamOlckOrkhOrya" +
    "OsgeOsmaOugrPalmPaucPermPhagPhli" +
    "PhlpPhnxPlrdPrtiRjngRohgRunrSamr" +
    "SarbSaurSgnwShawShrdSiddSindSinh" +
    "SogdSogoSoraSoyoSundSyloSyrcTagb" +
    "TakrTaleTaluTamlTangTavtTeluTfng" +
    "TglgThaaThaiTibtTirhTnsaTotoUgar" +
    "VaiiVithWaraWchoXpeoXsuxYeziYiii" +
    "Zanb"
)

comptime _SCRIPT_SAMPLE_POOL = (
    "𞤀𞤁𞤂𞤃𐔰𐔱𐔲𐔳𑜀𑜁𑜂𑜃ابتثجحخدذرزسشصضطظعغفقكلمنهوي" +
    "𐡀𐡁𐡂𐡃ԱԲԳԴ𐬀𐬁𐬂𐬃ᬀᬁᬂᬃᬄᬅ" +
    "ꚠꚡꚢꚣ𖫐𖫑𖫒𖫓ᯀᯁᯂᯃঀঁংঃঅআইঈ" +
    "𑰀𑰁𑰂𑰃˪˫ㄅㄆㄇㄈ𑀀𑀁𑀂𑀃𑀄𑀅⠀⠁⠂⠃" +
    "ᨀᨁᨂᨃᝀᝁᝂᝃ𑄀𑄁𑄂𑄃𑄄᐀ᐁᐂᐃ" +
    "𐊠𐊡𐊢𐊣ꨀꨁꨂꨃᎠᎡᎢᎣ𐾰𐾱𐾲𐾳" +
    "ϢϣϤϥ𒾐𒾑𒾒𒾓𐠀𐠁𐠂𐠃ЀЁЂЃЄЅІЇ" +
    "ऀँंःऄअआइ𑤀𑤁𑤂𑤃𑠀𑠁𑠂𑠃𐐀𐐁𐐂𐐃" +
    "𛰀𛰁𛰂𛰃𓀀𓀁𓀂𓀃𐔀𐔁𐔂𐔃𐿠𐿡𐿢𐿣" +
    "ሀሁሂሃሄህሆሇႠႡႢႣႤႥႦႧⰀⰁⰂⰃ𑵠𑵡𑵢𑵣" +
    "𑴀𑴁𑴂𑴃𐌰𐌱𐌲𐌳𑌀𑌁𑌂𑌃𑌅ͰͱͲͳ͵Ͷͷͺ" +
    "ઁંઃઅઆઇਁਂਃਅਆਇ가今" +
    "ᜠᜡᜢᜣ𐣠𐣡𐣢𐣣אבגדהוזחטיכלמנסעפצקרשתぁあぃいぅうぇえ" +
    "𔐀𔐁𔐂𔐃𖬀𖬁𖬂𖬃𞄀𞄁𞄂𞄃𐲀𐲁𐲂𐲃" +
    "𐌀𐌁𐌂𐌃ꦀꦁꦂꦃꦄ꤀꤁꤂꤃ァアィイゥウェエ" +
    "𑼀𑼁𑼂𑼃𑼄𐨀𐨁𐨂𐨐កខគឃងចឆជ𑈀𑈁𑈂𑈃" +
    "𖿤𘬀𘬁𘬂ಀಁಂಃ಄ಅಆಇ𑂀𑂁𑂂𑂃ᨠᨡᨢᨣ" +
    "ກຂຄຆງຈຉຊabcdefgABCDEFGᰀᰁᰂᰃᤀᤁᤂᤃ" +
    "𐘀𐘁𐘂𐘃𐀀𐀁𐀂𐀃ꓐꓑꓒꓓ𐊀𐊁𐊂𐊃" +
    "𐤠𐤡𐤢𐤣𑅐𑅑𑅒𑅓𑻠𑻡𑻢𑻣ࡀࡁࡂࡃ" +
    "𐫀𐫁𐫂𐫃𑱰𑱱𑱲𑱳𖹀𖹁𖹂𖹃𞠀𞠁𞠂𞠃" +
    "𐦠𐦡𐦢𐦣𐦀𐦁𐦂𐦃ഀഁംഃഄഅആഇ𑘀𑘁𑘂𑘃" +
    "᠀᠁᠄᠆᠐᠑᠒𖩀𖩁𖩂𖩃ꫠꫡꫢꫣ𑊀𑊁𑊂𑊃" +
    "ကခဂဃငစဆဇ𞓐𞓑𞓒𞓓𑦠𑦡𑦢𑦣𐪀𐪁𐪂𐪃" +
    "𐢀𐢁𐢂𐢃𑐀𑐁𑐂𑐃߀߁߂߃𖿡𛅰𛅱𛅲" +
    " ᚁᚂᚃ᱐᱑᱒᱓𐰀𐰁𐰂𐰃ଁଂଃଅଆଇ" +
    "𐒰𐒱𐒲𐒳𐒀𐒁𐒂𐒃𐽰𐽱𐽲𐽳𐡠𐡡𐡢𐡣" +
    "𑫀𑫁𑫂𑫃𐍐𐍑𐍒𐍓ꡀꡁꡂꡃ𐭠𐭡𐭢𐭣" +
    "𐮀𐮁𐮂𐮃𐤀𐤁𐤂𐤃𖼀𖼁𖼂𖼃𐭀𐭁𐭂𐭃" +
    "ꤰꤱꤲꤳ𐴀𐴁𐴂𐴃ᚠᚡᚢᚣࠀࠁࠂࠃ" +
    "𐩠𐩡𐩢𐩣ꢀꢁꢂꢃ𝠀𝠁𝠂𝠃𐑐𐑑𐑒𐑓" +
    "𑆀𑆁𑆂𑆃𑖀𑖁𑖂𑖃𑊰𑊱𑊲𑊳ඁංඃඅආඇ" +
    "𐼰𐼱𐼲𐼳𐼀𐼁𐼂𐼃𑃐𑃑𑃒𑃓𑩐𑩑𑩒𑩗" +
    "ᮀᮁᮂᮃꠀꠁꠂꠃ܀܁܂܃ܐᝠᝡᝢᝣ" +
    "𑚀𑚁𑚂𑚃ᥐᥑᥒᥓᦀᦁᦂᦃஂஃஅஆஇஈ" +
    "𖿠𗀀𗀁𗀂ꪀꪁꪂꪃఀఁంఃఅఆⴰⴱⴲⴳ" +
    "ᜀᜁᜂᜃހށނރกขฃคฅฆงจༀ༁༂༃༄༅༆༇" +
    "𑒀𑒁𑒂𑒃𖩰𖩱𖩲𖩳𞊐𞊑𞊒𞊓𐎀𐎁𐎂𐎃" +
    "ꔀꔁꔂꔃ𐕰𐕱𐕲𐕳𑢠𑢡𑢢𑢣𞋀𞋁𞋂𞋃" +
    "𐎠𐎡𐎢𐎣𒀀𒀁𒀂𒀃𐺀𐺁𐺂𐺃ꀀꀁꀂꀃ" +
    "𑨀𑨁𑨂𑨋"
)

# Four decimal digits per offset, with a final sentinel for the end of the sample pool.
comptime _SCRIPT_SAMPLE_OFFSETS = (
    "00000016003200480104012001280144" +
    "01620174019002020226024202580282" +
    "02940306031803380350036603780390" +
    "04060414043004460462048605020518" +
    "05340550056605820598062206460658" +
    "06740690070607260742076007780781" +
    "07840796081208560880089609120928" +
    "09440960097509871011103110471071" +
    "10871103112711431155117911931205" +
    "12171233124912611277129313091325" +
    "13371353136913851401141714331457" +
    "14731494151015221538156215781594" +
    "16101626164216501666167816901706" +
    "17241740175617721788180418201832" +
    "18481864188018961912192419401952" +
    "19641980199220082024204020562072" +
    "20902106212221382154216621782188" +
    "22002216222822402258227422862304" +
    "23162328233623602384240024162432" +
    "24482460247624922508252425402556" +
    "25682584"
)


def _sample_offset(index: Int) -> Int:
    var digits = _SCRIPT_SAMPLE_OFFSETS.as_bytes()
    var first = index * 4
    var offset = 0
    for i in range(first, first + 4):
        offset = offset * 10 + Int(digits[i]) - 48
    return offset


def script_sample(script: Script) -> Optional[String]:
    """Returns the characters for Fontconfig's FC_CHARSET query for this script."""
    var tags = _SCRIPT_SAMPLE_TAGS.as_bytes()
    var low = 0
    var high = len(tags) // 4
    while low < high:
        var mid = (low + high) // 2
        var at = mid * 4
        var tag = Script.from_bytes(ByteTag(tags[at], tags[at + 1], tags[at + 2], tags[at + 3]))
        if tag < script:
            low = mid + 1
        elif script < tag:
            high = mid
        else:
            var first = _sample_offset(mid)
            var end = _sample_offset(mid + 1)
            var samples = _SCRIPT_SAMPLE_POOL.as_bytes()
            return String(unsafe_from_utf8=samples[first:end])
    return None


def preferred_otlayout_tag(script: Script) -> Optional[String]:
    """Returns the OpenType layout tag preferred during fallback for this script."""
    if script == Script.from_str("Arab"):
        return String("arab")
    return None
