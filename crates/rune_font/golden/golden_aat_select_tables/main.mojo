from std.sys import argv

from rune_font.aat_select_tables import aat_select_tables


def main() raises:
    with open(argv()[1],"r") as fixture:
        for line in fixture.read().split("\n"):
            if line.byte_length()==0:continue
            var bits=Int(String(line))
            var result=aat_select_tables((bits&1)!=0,(bits&2)!=0,(bits&4)!=0,(bits&8)!=0)
            print(String(Int(result.use_morx))+" "+String(Int(result.use_kerx)))
