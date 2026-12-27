# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/use_shaper/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Script routing and default feature stages for the Universal Shaping Engine."""

comptime PREPROCESS_STAGE: UInt8 = 1
comptime RPHF_STAGE: UInt8 = 2
comptime PREF_STAGE: UInt8 = 3
comptime BASIC_STAGE: UInt8 = 4
comptime TOPO_STAGE: UInt8 = 5
comptime PRESENTATION_STAGE: UInt8 = 6

comptime ISOL_MASK: UInt32 = 1 << 0
comptime FINA_MASK: UInt32 = 1 << 1
comptime MEDI_MASK: UInt32 = 1 << 4
comptime INIT_MASK: UInt32 = 1 << 6
comptime RPHF_MASK: UInt32 = 1 << 12

# Contiguous four-byte records in the order listed in upstream.
comptime USE_SCRIPTS = (
    "bng3dev3gjr3gur3knd3mlm3ory3tel3tml3"
    "mongbuhdhanotglgtagblimbtalebugikharsylotfng"
    "balinko phagchamkalilepcrjngsaursundegypjavakthimteilanatavt"
    "batkbrahmandcakmplrdshrdtakr"
    "duplgrankhojsindmahjmanimodihmngphlpsiddtirhahommult"
    "adlmbhksmarcnewagonmsoyozanbdogrgongrohgmakamedfsogosogd"
    "elymnandhmnpwchochrsdiakkitsyezicpmnougrtnsatotovith"
    "kawinagmgaragukhkraionaosunutodrtutgberfsidttayotolsjurcpcunseal"
)
comptime JOINING_SCRIPTS = "adlmchrsrohgmandmanimongnko ougrphagphlpsogd"


def _has_tag(table: Span[UInt8, _], tag: String) -> Bool:
    var tag_bytes = tag.as_bytes()
    if len(tag_bytes) != 4:
        return False
    for index in range(0, len(table), 4):
        if (
            table[index] == tag_bytes[0]
            and table[index + 1] == tag_bytes[1]
            and table[index + 2] == tag_bytes[2]
            and table[index + 3] == tag_bytes[3]
        ):
            return True
    return False


def is_use_script(tag: String) -> Bool:
    return _has_tag(USE_SCRIPTS.as_bytes(), tag)


def use_has_arabic_joining(tag: String) -> Bool:
    return _has_tag(JOINING_SCRIPTS.as_bytes(), tag)


@fieldwise_init
struct UseFeatureStage(Copyable, ImplicitlyCopyable):
    var stage: UInt8
    var mask: UInt32


def use_gsub_feature_stage(tag: String, is_rtl: Bool) -> Optional[UseFeatureStage]:
    if is_rtl and (tag == "rtla" or tag == "rtlm"):
        return UseFeatureStage(0, 0)
    if _has_tag("loclccmpnuktakhn".as_bytes(), tag):
        return UseFeatureStage(PREPROCESS_STAGE, 0)
    if _has_tag("rkrfabvfblwfhalfpstfvatucjct".as_bytes(), tag):
        return UseFeatureStage(BASIC_STAGE, 0)
    if _has_tag("abvsblwshalnprespstsrligrcltcaltligaclig".as_bytes(), tag):
        return UseFeatureStage(PRESENTATION_STAGE, 0)
    match tag:
        case "rphf":
            return UseFeatureStage(RPHF_STAGE, RPHF_MASK)
        case "pref":
            return UseFeatureStage(PREF_STAGE, 0)
        case "isol":
            return UseFeatureStage(TOPO_STAGE, ISOL_MASK)
        case "init":
            return UseFeatureStage(TOPO_STAGE, INIT_MASK)
        case "medi":
            return UseFeatureStage(TOPO_STAGE, MEDI_MASK)
        case "fina":
            return UseFeatureStage(TOPO_STAGE, FINA_MASK)
        case _:
            return Optional[UseFeatureStage]()


def use_gpos_feature_stage(tag: String) -> Optional[UseFeatureStage]:
    if _has_tag("distabvmblwmcurskernmarkmkmk".as_bytes(), tag):
        return UseFeatureStage(0, 0)
    return Optional[UseFeatureStage]()
