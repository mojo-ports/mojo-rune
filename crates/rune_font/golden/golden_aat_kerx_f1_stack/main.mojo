from std.sys import argv

from rune_font.aat_kerx_f1_stack import aat_kerx_f1_stack_step


def main() raises:
    with open(argv()[1], "r") as fixture:
        for line in fixture.read().split("\n"):
            if line.byte_length() == 0:
                continue
            var p = String(line).split("|")
            var stack = List[UInt32]()
            for item in String(p[0]).split(","):
                stack.append(UInt32(Int(String(item))))
            var depth = aat_kerx_f1_stack_step(stack, Int(String(p[1])), UInt32(Int(String(p[2]))), UInt16(Int(String(p[3]))), String(p[4]) == "1")
            var out = String()
            for i in range(len(stack)):
                if i > 0:
                    out += ","
                out += String(stack[i])
            print(String(depth) + "|" + out)
