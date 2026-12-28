from pathlib import Path
import random


ROOT = Path(__file__).parent
SEED = 42043
PER_CATEGORY = 400
CATEGORIES = {
    "basic": [
        "က", "ခ", "ဂ", "ဃ", "င", "စ", "ဆ", "ဇ", "ဈ", "ည", "ဋ", "ဌ", "ဍ", "ဎ", "ဏ", "တ", "ထ", "ဒ", "ဓ", "န", "ပ", "ဖ", "ဗ", "ဘ", "မ", "ယ", "ရ", "လ", "ဝ", "သ", "ဟ", "အ",
        "ကက", "မမ", "မြန်မာ", "စာ",
    ],
    "vowels_and_tones": [
        "ကာ", "ကိ", "ကီ", "ကု", "ကူ", "ကေ", "ကို", "ကော", "ကံ", "ကံ့", "ကန်", "ကင်း", "ကောင်း", "မြို့", "စာအုပ်", "ဘာသာ",
        "မင်္ဂလာ", "နိုင်ငံ", "အိမ်", "နေ့", "လူ", "ကြီး", "လှ", "မြန်မာစာ",
    ],
    "medials": [
        "ကျ", "ကြ", "ကွ", "ကှ", "ကျွ", "ကြွ", "ပြ", "မြ", "လျ", "လွ", "သျ", "သြ", "မျှ", "မြန်မာ", "ကျောင်း", "ကျေးဇူး",
        "ပြည်", "ကြည့်", "လျှင်", "ရွာ", "ခွင့်", "လှည့်",
    ],
    "stacks_and_kinzi": [
        "က္က", "က္တ", "န္တ", "မ္ပ", "မ္မ", "ပ္ပ", "စ္စ", "ဿ", "င်္က", "င်္ဂ", "င်္စ", "င်္တ", "င်္ပ", "င်္မ", "မြတ်", "တက္ကသိုလ်",
        "သင်္ကြန်", "အင်္ဂလိပ်", "မန္တလေး", "သက္ကရာဇ်", "ကြံ့ခိုင်", "စင်္ကြံ",
    ],
    "controls_and_mixed": [
        "က\u200dျ", "က\u200cျ", "က္က\u200d", "မြန်မာ ၁၂၃၄၅၆၇၈၉၀", "၂၀၁၄", "မင်္ဂလာပါ။", "ကျေးဇူးတင်ပါတယ်။",
        "မြန်မာနိုင်ငံ", "အက္ခရာ၊ စာလုံး။", "၎င်း", "၍", "၏", "၌", "၎", "၀၁၂၃၄၅၆၇၈၉",
    ],
}


def main() -> None:
    rng = random.Random(SEED)
    rows: list[str] = []
    labels: list[str] = []
    for name, choices in CATEGORIES.items():
        for i in range(PER_CATEGORY):
            count = 1 + i % 3
            rows.append(" ".join(rng.choice(choices) for _ in range(count)))
            labels.append(name)
    (ROOT / "myanmar_2k.txt").write_text("\n".join(rows) + "\n", encoding="utf-8")
    (ROOT / "categories_2k.txt").write_text("\n".join(labels) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
