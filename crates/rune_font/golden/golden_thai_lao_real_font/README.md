# Thai and Lao real-font corpus

`thai_2k.txt` contains 2,000 deterministic Thai samples generated with seed
424242. `thai_1k.txt` and `lao_1k.txt` remain available as the original
1,000-sample corpora. Regenerate all three files with:

```sh
python3 crates/rune_font/golden/golden_thai_lao_real_font/gen_corpus.py
```

Run Rust and Mojo against the installed Thonburi face and the expanded Thai
corpus with:

```sh
crates/rune_font/golden/golden_aat_kerx_f4_real_font/run.sh \
  /System/Library/Fonts/Supplemental/Thonburi.ttc thai \
  @crates/rune_font/golden/golden_thai_lao_real_font/thai_2k.txt
```
