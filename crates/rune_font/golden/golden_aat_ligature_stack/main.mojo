from std.sys import argv

from rune_font.aat_ligature_stack import aat_restore_ligature_stack


def main() raises:
    with open(argv()[1],"r") as fixture:
        for line in fixture.read().split("\n"):
            if line.byte_length()==0:continue
            var p=String(line).split("|")
            var stack=List[UInt32]()
            if p[0].byte_length()!=0:
                for item in String(p[0]).split(","):stack.append(UInt32(Int(String(item))))
            var stored=List[UInt32]()
            if p[1].byte_length()!=0:
                for item in String(p[1]).split(","):stored.append(UInt32(Int(String(item))))
            aat_restore_ligature_stack(stack,Span(stored))
            var out=String()
            for i in range(len(stack)):
                if i!=0:out+=","
                out+=String(stack[i])
            print(out)
