from pathlib import Path
import random


RNG_SEED = 42042
PRECOMPOSED_COUNT = 1000
DECOMPOSED_COUNT = 1000


def decompose(ch: str) -> str:
    s_index = ord(ch) - 0xAC00
    leading = 0x1100 + s_index // 588
    vowel = 0x1161 + (s_index % 588) // 28
    trailing = 0x11A7 + s_index % 28
    result = chr(leading) + chr(vowel)
    if trailing != 0x11A7:
        result += chr(trailing)
    return result


def main():
    rng = random.Random(RNG_SEED)
    syllables = [chr(0xAC00 + rng.randrange(11172)) for _ in range(5000)]
    rows = []
    for i in range(PRECOMPOSED_COUNT):
        length = 1 + i % 4
        rows.append("".join(syllables[i * 2 : i * 2 + length]))
    for i in range(DECOMPOSED_COUNT):
        length = 1 + i % 3
        rows.append("".join(decompose(ch) for ch in syllables[2000 + i * 2 : 2000 + i * 2 + length]))
    target = Path(__file__).with_name("hangul_2k.txt")
    target.write_text("\n".join(rows) + "\n", encoding="utf-8")
    print(f"wrote {len(rows)} deterministic Hangul strings to {target}")


if __name__ == "__main__":
    main()
