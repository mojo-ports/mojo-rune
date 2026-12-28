#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT
python3 - "$work_dir" <<'PY'
import pathlib, struct, sys
root = pathlib.Path(sys.argv[1])
source = pathlib.Path('upstream/src/crates/rune-font/src/ot/aat/feat.rs').read_text().splitlines()
start = next(i for i, line in enumerate(source) if line.startswith('pub(crate) fn resolve_chain_flags'))
depth = 0
seen = False
for index in range(start, len(source)):
    depth += source[index].count('{') - source[index].count('}')
    seen |= '{' in source[index]
    if seen and depth == 0:
        end = index + 1
        break
root.joinpath('resolve_chain_flags.rs').write_text('\n'.join(source[start:end]) + '\n')
def u16(value): return struct.pack('>H', value)
def u32(value): return struct.pack('>I', value & 0xffffffff)
def feature_record(selector, enable, disable):
    return u16(6) + u16(selector) + u32(enable) + u32(disable)
def make_chain():
    records = feature_record(0, 2, 0xfffffffd) + feature_record(1, 4, 0xfffffffb)
    subtables = b''.join(u32(12) + u32(coverage) + u32(flags) for coverage, flags in [
        (0x20000002, 1), (0x20000004, 2), (0x20000002, 4), (0x80000005, 4),
    ])
    return u32(1) + u32(16 + len(records) + len(subtables)) + u32(2) + u32(4) + records + subtables
feat_exclusive = u32(0x10000) + u16(1) + u16(0) + u32(0) + u16(6) + u16(0) + u32(24) + u16(0x8000) + u16(0)
chain = make_chain()
cases = [
    (feat_exclusive, 'tnum=1@1:5;pnum=1@3:8', chain, [0,0,1,1,2,3,4,4,5,6,7,8,8,9], 0),
    (feat_exclusive, 'tnum=1@1:3;pnum=1@5:7', chain, list(range(9)), 0),
    (feat_exclusive, 'pnum=1@0:1;tnum=1@0:1', chain, [0], 0),
    (b'', 'tnum=1@1:3', chain, [0,1,2,3], 0),
    (feat_exclusive, '-', chain, [], 0),
]
def encode_features(features): return features if features else '-'
def encode_clusters(clusters): return ','.join(map(str, clusters)) if clusters else '-'
root.joinpath('cases.txt').write_text(''.join(
    (feat.hex() if feat else '-') + '|' + encode_features(features) + '|' + chain.hex() + '|'
    + encode_clusters(clusters) + '|' + str(rtl) + '\n'
    for feat, features, chain, clusters, rtl in cases
))
PY
MORX_CLUSTER_PLAN_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet \
  --manifest-path crates/rune_font/golden/golden_aat_morx_cluster_plan/Cargo.toml \
  < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" \
  pixi run mojo build --target-accelerator=none --Werror -I crates -I port \
  crates/rune_font/golden/golden_aat_morx_cluster_plan/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s grouped morx cluster-plan cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
