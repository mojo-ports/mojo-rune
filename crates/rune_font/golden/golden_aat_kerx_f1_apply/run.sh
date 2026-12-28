#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - "$work_dir" > "$work_dir/cases.txt" <<'PY'
import pathlib,struct,sys
state=pathlib.Path('upstream/src/crates/rune-font/src/ot/aat/state.rs').read_text().splitlines()
struct_at=next(i for i,line in enumerate(state) if line.startswith('pub(crate) struct StxHeader'))
start=struct_at-1
end=next(i for i,line in enumerate(state) if line.startswith('/// Looks up a big-endian'))
pathlib.Path(sys.argv[1],'stx_impl.rs').write_text('\n'.join(state[start:end])+'\n')
s=next(i for i,line in enumerate(state) if line.startswith('pub(crate) fn lookup_u16'))
e=next(i for i,line in enumerate(state) if line.startswith('const MAX_EOT_DONT_ADVANCE'))
pathlib.Path(sys.argv[1],'lookup.rs').write_text('\n'.join(state[s:e])+'\n')
s=next(i for i,line in enumerate(state) if line.startswith('pub(crate) fn advance_state'))
depth=0;seen=False
for i in range(s,len(state)):
    depth+=state[i].count('{')-state[i].count('}')
    seen|='{' in state[i]
    if seen and depth==0:e=i+1;break
pathlib.Path(sys.argv[1],'advance.rs').write_text('\n'.join(state[s:e])+'\n')
kerx=pathlib.Path('upstream/src/crates/rune-font/src/ot/aat/kerx.rs').read_text().splitlines()
s=next(i for i,line in enumerate(kerx) if line.startswith('fn apply_format_1'))
depth=0;seen=False
for i in range(s,len(kerx)):
    depth+=kerx[i].count('{')-kerx[i].count('}')
    seen|='{' in kerx[i]
    if seen and depth==0:e=i+1;break
pathlib.Path(sys.argv[1],'apply_format_1.rs').write_text('\n'.join(kerx[s:e])+'\n')
def make(values, push=0x8000, action=0, action_offset=None):
    lookup=struct.pack('>HHHHH',0,0,1,1,1)
    state_off=20+len(lookup);entry_off=state_off+6;values_off=entry_off+18 if action_offset is None else action_offset
    header=struct.pack('>IIII',3,20,state_off,entry_off)+struct.pack('>I',values_off)
    states=struct.pack('>HHH',0,1,2)
    entries=struct.pack('>HHH',0,0,action)+struct.pack('>HHH',0,push,0xffff)+struct.pack('>HHH',0,0,0xffff)
    body=header+lookup+states+entries
    if action_offset is None:body+=b''.join(struct.pack('>h',v) for v in values)
    return body
glyphs='1,10,100,20,30,2,-1;2,11,200,40,50,1,-2'
cases=[
 (make([12,15]),0,0,20,(10,11),glyphs),
 (make([12,99,15]),2,0,20,(10,11),glyphs),
 (make([-32767]),0,1,20,(10,11),glyphs),
 (make([12,15]),0,0,20,(10,),glyphs),
 (make([12,15],push=0),0,0,20,(10,11),glyphs),
 (make([12,15]),0,0,1,(10,11),glyphs),
 (make([12,15],push=0xC000),0,0,12,(10,11),'1,10,100,20,30,2,-1'),
 (b'\0',0,0,20,(10,11),glyphs),
 (make([]),0,0,20,(10,11),''),
 (make([],action_offset=999),0,0,20,(10,11),glyphs),
]
for body,tuples,cross,budget,enabled,gs in cases:
    print(body.hex()+f'|{tuples}|{cross}|{budget}|'+','.join(map(str,enabled))+'|'+gs)
PY
KERX_F1_APPLY_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_kerx_f1_apply/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_kerx_f1_apply/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s kerx format-1 state-application cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
