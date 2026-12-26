# Porting guide: Rune (Rust) -> Mojo 1.3

Upstream (read-only reference): `upstream/src/crates/<crate>`. Project: this directory (Pixi-managed).
Use `pixi run` for Mojo commands; do not use uv or pip. Run: `pixi run mojo run --Werror -I <dir> <file>.mojo`.
Tests: `std.testing` + `TestSuite.discover_tests[__functions_in_module()]().run()`.

## Rules
- Every ported file starts with:
  `# Ported from Rune (https://github.com/anomalyco/rune), crates/<crate>/src/<file>.rs`
  `# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.`
- Build and test with `--Werror` (turns non-exhaustive `match` into an error). No warnings left behind.
- Rust enums: no payload -> `enum X(Copyable, ImplicitlyCopyable): case A ...`; with payload -> `union X(Copyable): case A(T1, T2)`
  (payloads positional only; wrap named fields in a struct). Use `match`, never integer tags.
- Rust `Vec<T>` -> `List[T]`; fixed arrays -> `SIMD[...]` or fields (InlineArray is not importable in 1.3);
  list literal needs a type: `var x: List[Float32] = [1.0, 2.0]`. Float literals in ternaries need `Float32(...)`.
- Mojo 1.3 facts: stdlib imports need `std.` prefix (`from std.math import ...`); no `@parameter` closures, pass state explicitly;
  `def` does not imply raises, mark test functions `raises`; `@fieldwise_init` for plain structs; macOS `sed -i ''`.
- No compile-time data-race checks in Mojo: keep code single-threaded.
- Data layout: arena of parallel `List`s indexed by `UInt32` handles (like upstream LayoutStore), not pointer trees.
- Keep upstream names (snake_case) so the port stays diffable. Port upstream's own tests too.

## Verification (required)
Create a scratch Rust crate under `scratch/<yourname>/` with a path dependency on the
upstream crate, print golden values (stable text format), print the same from Mojo, and diff numerically with python3 -I.
Report max error. Example: scratchpad/golden (motion). Never edit `upstream/`.

## Ownership (do not touch other agents' dirs)
- `motion/`  -> motion agent  (spring.mojo, layer.mojo, curve.mojo, ...)
- `justify/` -> justify agent
- `layout/`  -> layout agent

## Float exactness
Mojo fuses `a*b+c` into fma by default. For bit-exact golden comparisons against Rust build/run with
`--fp-mode contract=off`. Ordinary tests pass either way.

## Shared-directory safety (added after a collision)
- Other agents (e.g. Codex) work in this tree at the same time. Only edit files in the directory you were given.
- Never delete or overwrite a file you did not create in this session. If you find files you did not write, stop that part
  and report their names and mtimes in your final report instead of replacing them.
- Do not touch these Codex-owned dirs: base64/ time/ url/ log/ text_types/ shape/ text_raster/ text/ el/
- Do not edit ROADMAP.md (the main session updates it).
