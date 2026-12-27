from std.sys import argv
from rune_font.be import Tag
from rune_font.otl import FeatureSetting, LayoutTable
from rune_font.thai_ot import has_thai_ot_shaping


def _features(mode: Int) -> List[FeatureSetting]:
    var features = List[FeatureSetting]()
    if mode == 1 or mode == 4:
        features.append(FeatureSetting(Tag.new("ccmp"), 0))
        if mode == 4:
            features.append(FeatureSetting(Tag.new("ccmp"), 3))
    elif mode == 2:
        features.append(FeatureSetting(Tag.new("mark"), 0))
    elif mode == 3:
        features.append(FeatureSetting(Tag.new("mkmk"), 0))
    elif mode == 5:
        features.append(FeatureSetting(Tag.new("mark"), 1))
        features.append(FeatureSetting(Tag.new("mark"), 0))
    return features^


def main() raises:
    var dir = String(argv()[1])
    var gsubs = List[Optional[LayoutTable]]()
    var gposs = List[Optional[LayoutTable]]()
    gsubs.append(Optional[LayoutTable]())
    gposs.append(Optional[LayoutTable]())
    for i in range(1, 11):
        var path = dir + "/" + String(i) + ".bin"
        var data = open(path, "r").read_bytes()
        gsubs.append(LayoutTable(data.copy(), Tag.new("GSUB")))
        gposs.append(LayoutTable(data^, Tag.new("GPOS")))
    var scripts: List[Tag] = [Tag.new("latn"), Tag.new("thai"), Tag.new("DFLT"), Tag.new("lao ")]
    var languages: List[Optional[Tag]] = [Optional[Tag](), Tag.new("THA "), Tag.new("ENG ")]
    var values: List[Int16] = [-4096, 8192, 12289]
    for gsub in gsubs:
        for gpos in gposs:
            for script in scripts:
                for language in languages:
                    for mode in range(6):
                        var features = _features(mode)
                        var coords = List[Int16]()
                        print(Int(has_thai_ot_shaping(gsub, gpos, script, language, features, coords)))
                        for value in values:
                            coords = [value]
                            print(Int(has_thai_ot_shaping(gsub, gpos, script, language, features, coords)))
