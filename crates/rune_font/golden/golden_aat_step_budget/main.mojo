from std.sys import argv

from rune_font.aat_step_budget import aat_step_budget


def _parse_u64(text:String)->UInt64:
    var value:UInt64=0
    for i in range(text.byte_length()):
        value=value*10+UInt64(text.as_bytes()[i]-UInt8(ord('0')))
    return value


def main() raises:
    with open(argv()[1],"r") as fixture:
        for line in fixture.read().split("\n"):
            if line.byte_length()==0:continue
            var count=_parse_u64(String(line))
            print(String(aat_step_budget(count)))
