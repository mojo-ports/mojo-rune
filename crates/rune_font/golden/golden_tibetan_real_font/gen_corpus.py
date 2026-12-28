from pathlib import Path
import random


ROOT = Path(__file__).parent
SEED = 42044
PER_CATEGORY = 400
CATEGORIES = {
    "basic": [
        "ཀ", "ཁ", "ག", "ང", "ཅ", "ཆ", "ཇ", "ཉ", "ཏ", "ཐ", "ད", "ན", "པ", "ཕ", "བ", "མ", "ཙ", "ཚ", "ཛ", "ཝ", "ཞ", "ཟ", "འ", "ཡ", "ར", "ལ", "ཤ", "ས", "ཧ", "ཨ",
        "ཀཀ", "མམ", "བོད", "ལམ",
    ],
    "vowels": [
        "ཀི", "ཀུ", "ཀེ", "ཀོ", "གི", "གུ", "མེ", "ལོ", "དགེ", "བདེ", "བོད་སྐད", "ཆོས",
        "རྒྱལ", "སྐུ", "ཁ་བ", "དཔལ", "གངས", "མི", "ཡུལ", "མཐོ",
    ],
    "subjoined_stacks": [
        "ཀྱ", "ཀྲ", "ཀླ", "གྱ", "གྲ", "གླ", "ཁྱ", "ཁྲ", "ཁླ", "པྱ", "པྲ", "ཕྱ", "ཕྲ", "བྱ", "བྲ", "མྱ", "མྲ", "སྒ", "སྐ", "སྟ", "སྤ", "བསྒྲ",
        "རྒྱ", "བཀྲ", "དགྲ", "བསྐྱོད", "སྐྱེ", "བརྒྱ", "གཞི", "གཟུགས",
    ],
    "marks_and_syllables": [
        "ཀཾ", "ཀཿ", "ཀྃ", "ཀ྄", "ཨཱ", "ཨི", "ཨུ", "ཨེ", "ཨོ", "བཀྲ་ཤིས", "ཐུགས་རྗེ", "མི་རྟག",
        "འགྲོ་བ", "དགའ་བ", "སྙིང", "བསམ", "གཟིགས", "གྲུབ", "དབྱངས", "འཕགས",
    ],
    "spaces_punctuation_digits": [
        "བོད་ སྐད", "བཀྲ་ཤིས།", "དགེ་ལེགས།", "༄༅།", "།", "༎", "༏", "༐", "༑", "༔", "༠༡༢༣༤༥༦༧༨༩", "༢༠༢༦",
        "༡༢༣", "བོད་༡༢༣", "ཀ་ ཁ་ ག", "བདེ་ལེགས།", "བོད་ཡིག",
    ],
}


def main() -> None:
    rng = random.Random(SEED)
    rows: list[str] = []
    labels: list[str] = []
    for name, choices in CATEGORIES.items():
        for i in range(PER_CATEGORY):
            count = 1 + i % 3
            rows.append("་".join(rng.choice(choices) for _ in range(count)))
            labels.append(name)
    (ROOT / "tibetan_2k.txt").write_text("\n".join(rows) + "\n", encoding="utf-8")
    (ROOT / "categories_2k.txt").write_text("\n".join(labels) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
