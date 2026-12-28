# CoreText 50-family parity gate

The checked-in `golden_sysfont_50_family_parity.mojo` is generated on this Mac by the Rust
`installed_families` and `family_coverage` APIs. It records the first 50 sorted installed families,
their monospace and weight metadata, and default-face coverage for `A`, `a`, `0`, `中`, `あ`, and
`😀`. Regenerate it from the repository root with:

```sh
cargo run --offline --quiet --manifest-path crates/rune_text_fonts/tests/sysfont_50_parity_oracle/Cargo.toml > crates/rune_text_fonts/golden/golden_sysfont_50_family_parity.mojo
```

The Mojo test must link CoreText/CoreFoundation/Foundation and the C system-file bridge. On this
Mac, build and run it with:

```sh
clang -dynamiclib -fPIC -o /tmp/librune_font_file_bridge.dylib crates/rune_text_fonts/sysfont_file_bridge.c
pixi run mojo build --target-accelerator=none --Werror -I crates -o /tmp/test_sysfont_50_family_parity -Xlinker -framework -Xlinker CoreText -Xlinker -framework -Xlinker CoreFoundation -Xlinker -framework -Xlinker Foundation -Xlinker /tmp/librune_font_file_bridge.dylib crates/rune_text_fonts/tests/test_sysfont_50_family_parity.mojo
/tmp/test_sysfont_50_family_parity
```

The fixture is intentionally host-specific: it advances the step-40 gate for this Mac and should
be regenerated on a different Mac before using it there.
