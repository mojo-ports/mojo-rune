#!/bin/sh
# Ported from Rune (https://github.com/anomalyco/rune). Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Builds and runs the Rust golden printer for pipelines/vulkan_cache against upstream/src.
# Usage: sh crates/rune_render_core/golden/pipelines_vulkan_cache/run_rust.sh > rust.txt
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
UP=$(cd "$HERE/../../../../upstream/src/crates" && pwd)
VC="$UP/rune-render-core/src/pipelines/vulkan_cache"
T=$(mktemp -d)
cp "$UP/rune-core/src/blake3.rs" "$T/blake3.rs"
cp "$UP/rune-core/src/blake3/parallel.rs" "$T/parallel.rs"
cp "$VC/coordinator/handle.rs" "$T/handle.rs"
cp "$VC/coordinator/state.rs" "$T/state.rs"
cp "$HERE/golden.rs" "$T/golden.rs"
# vulkan_cache.rs minus its module-level `pub mod` / `pub use` lines (their storage and runtime
# modules need wgpu; this printer covers only the pure functions).
python3 - "$VC.rs" "$T/vulkan_cache.rs" <<'PY'
import sys
src = open(sys.argv[1]).read().split("\n")
out, pending, i = [], [], 0
while i < len(src):
    s = src[i].strip()
    if s.startswith("#[cfg") or s.startswith("#[path"):
        pending.append(src[i]); i += 1; continue
    if s.startswith("pub mod ") or s.startswith("pub use "):
        pending = []
        while not src[i].rstrip().endswith(";"):
            i += 1
        i += 1; continue
    out.extend(pending); pending = []
    out.append(src[i]); i += 1
open(sys.argv[2], "w").write("\n".join(out).replace("rune_core::blake3", "crate::blake3"))
PY
rustc --edition 2024 -A warnings --cfg 'feature="test-hooks"' -o "$T/golden_rs" "$T/golden.rs"
"$T/golden_rs"
rm -rf "$T"
