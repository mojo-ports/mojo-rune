from std.sys import argv

from rune_font.aat_feature import aat_feature_selector, AatFeatureSelector


def main() raises:
    with open(argv()[1], "r") as fixture:
        for line in fixture.read().split("\n"):
            var part = line.split(" ")
            if len(part) != 2 or part[0].byte_length() != 4:
                continue
            var value = UInt32(Int(String(part[1])))
            var result = aat_feature_selector(String(part[0]), value)
            if result:
                var selector = result.value()
                print(String(selector.feature_type) + " " + String(selector.selector) + " " + String(Int(selector.is_exclusive)))
            else:
                print("-")
