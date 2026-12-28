# Golden driver: prints the same lines as golden/keys/main.rs.
from rune_core.keys import KeyPlatform, Mods, fold, held, primary_alone_on


def pname(p: KeyPlatform) -> String:
    if p == KeyPlatform.Mac:
        return "mac"
    if p == KeyPlatform.Windows:
        return "windows"
    return "linux"


def lower(b: Bool) -> String:
    if b:
        return "true"
    return "false"


def main():
    var platforms = List[KeyPlatform]()
    platforms.append(KeyPlatform.Mac)
    platforms.append(KeyPlatform.Windows)
    platforms.append(KeyPlatform.Linux)
    for p in platforms:
        for bits in range(64):
            print(
                "fold " + pname(p) + " " + String(bits) + " "
                + String(Int(fold(UInt8(bits), p)))
            )
    for p in platforms:
        for m in range(32):
            var mods = Mods(
                (m & 1) != 0, (m & 2) != 0, (m & 4) != 0, (m & 8) != 0, (m & 16) != 0
            )
            print(
                "held " + pname(p) + " " + String(m) + " "
                + String(Int(held(mods, p))) + " primary_alone "
                + lower(primary_alone_on(mods, p))
            )
