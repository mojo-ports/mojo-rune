from rune_font.myanmar_category import myanmar_category


def main():
    var hex_digits = "0123456789abcdef".as_bytes()
    for block in range(0x1100):
        var line = String()
        var start = block * 256
        for cp in range(start, start + 256):
            if cp < 0xD800 or cp >= 0xE000:
                var category = Int(myanmar_category(UInt32(cp)))
                line += chr(Int(hex_digits[category >> 4]))
                line += chr(Int(hex_digits[category & 15]))
        print(line)
