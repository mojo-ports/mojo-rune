#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - "$work_dir" > "$work_dir/cases.txt" <<'PY'
import pathlib,struct,sys
state=pathlib.Path('upstream/src/crates/rune-font/src/ot/aat/state.rs').read_text().splitlines()
struct_at=next(i for i,line in enumerate(state) if line.startswith('pub(crate) struct StxHeader'))
end=next(i for i,line in enumerate(state) if line.startswith('/// Looks up a big-endian'))
pathlib.Path(sys.argv[1],'stx_impl.rs').write_text('\n'.join(state[struct_at-1:end])+'\n')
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
def extract(start,name):
    s=next(i for i,line in enumerate(kerx) if line.startswith(start));depth=0;seen=False
    for i in range(s,len(kerx)):
        depth+=kerx[i].count('{')-kerx[i].count('}')
        seen|='{' in kerx[i]
        if seen and depth==0:e=i+1;break
    pathlib.Path(sys.argv[1],name).write_text('\n'.join(kerx[s:e])+'\n')
extract('fn resolve_f4_anchors','resolve_f4_anchors.rs')
extract('fn apply_format_4','apply_format_4.rs')
anchor_start=next(i for i,line in enumerate(kerx) if line.strip().startswith('pub fn anchor('))
depth=0;seen=False
for i in range(anchor_start,len(kerx)):
    depth+=kerx[i].count('{')-kerx[i].count('}')
    seen|='{' in kerx[i]
    if seen and depth==0:anchor_end=i+1;break
anchor='\n'.join(kerx[anchor_start:anchor_end]).replace('pub fn anchor','fn anchor')
pathlib.Path(sys.argv[1],'ankr_anchor.rs').write_text("impl Ankr<'_> {\n"+anchor+"\n}\n")
def body(action_off=52,action_index=0,actions=((10,20,3,5),),bad_action=False,action_type=2):
    lookup=struct.pack('>HHHH',0,1,1,2) # gid 1 -> class 1, gid 2 -> class 2
    state_off=28;entry_off=34
    header=struct.pack('>IIII',3,20,state_off,entry_off)+struct.pack('>I',(action_type<<30)|(action_off&0xffffff))
    states=struct.pack('>HHH',0,1,2)
    entries=struct.pack('>HHH',0,0,0xffff)+struct.pack('>HHH',0,0x8000,0xffff)+struct.pack('>HHH',0,0,action_index)
    data=header+lookup+states+entries
    if bad_action: action_off=999
    if action_off>len(data): return data
    data+=b'\0'*(action_off-len(data))
    for vals in actions:
        data+=struct.pack('>HH',*vals) if action_type in (0,1) else struct.pack('>hhhh',*vals)
    return data
glyphs='1,7,500,0,0,0,0;2,9,450,0,0,0,0'
ankr=struct.pack('>HHII',0,0,12,20)+struct.pack('>HHHH',0,0,0,8)+struct.pack('>IhhIhh',1,10,20,1,3,5)
cases=[(body(),b'',64,glyphs),(body(actions=((1,2,3,4),)),b'',64,glyphs),(body(action_index=1),b'',64,glyphs),(body(),b'',2,glyphs),(body(action_off=999,bad_action=True),b'',64,glyphs),(b'\0',b'',64,glyphs),(body(actions=((0,0),),action_type=1),ankr,64,glyphs),(body(actions=((0,1),),action_type=1),ankr,64,glyphs),(body(actions=((0,0),),action_type=0),b'',64,glyphs)]
for data,anchors,budget,gs in cases: print(data.hex()+'|'+anchors.hex()+f'|{budget}|{gs}')
PY
KERX_F4_APPLY_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_kerx_f4_apply/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_kerx_f4_apply/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s kerx format-4 literal/ankr action state cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
