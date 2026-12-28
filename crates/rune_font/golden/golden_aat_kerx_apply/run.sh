#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
python3 - "$work_dir" > "$work_dir/cases.txt" <<'PY'
import pathlib,struct,sys
state=pathlib.Path('upstream/src/crates/rune-font/src/ot/aat/state.rs').read_text().splitlines()
stx_at=next(i for i,line in enumerate(state) if line.startswith('pub(crate) struct StxHeader'))
stx_end=next(i for i,line in enumerate(state) if line.startswith('/// Looks up a big-endian'))
pathlib.Path(sys.argv[1],'stx_impl.rs').write_text('\n'.join(state[stx_at-1:stx_end])+'\n')
s=next(i for i,line in enumerate(state) if line.startswith('pub(crate) fn lookup_u16'))
lookup_end=next(i for i,line in enumerate(state) if line.startswith('const MAX_EOT_DONT_ADVANCE'))
pathlib.Path(sys.argv[1],'lookup.rs').write_text('\n'.join(state[s:lookup_end])+'\n')
def extract_lines(lines,start):
    s=next(i for i,line in enumerate(lines) if line.strip().startswith(start))
    depth=0;seen=False
    for i in range(s,len(lines)):
        depth+=lines[i].count('{')-lines[i].count('}')
        seen|='{' in lines[i]
        if seen and depth==0:return '\n'.join(lines[s:i+1])+'\n'
    raise RuntimeError(start)
pathlib.Path(sys.argv[1],'advance.rs').write_text(extract_lines(state,'pub(crate) fn advance_state'))
kerx=pathlib.Path('upstream/src/crates/rune-font/src/ot/aat/kerx.rs').read_text().splitlines()
helper_names=['fn flip_glyphs','fn apply_simple','fn lookup_format_0','fn lookup_format_2','fn lookup_format_6','fn apply_format_1']
pathlib.Path(sys.argv[1],'kerx_helpers.rs').write_text(''.join(extract_lines(kerx,n) for n in helper_names))
pathlib.Path(sys.argv[1],'kerx_apply.rs').write_text("impl Kerx<'_> {\n"+extract_lines(kerx,'pub(crate) fn apply')+"}\n")
def pair_body(pairs):return struct.pack('>IIII',len(pairs),0,0,0)+b''.join(struct.pack('>Ih',(l<<16)|r,v) for l,r,v in pairs)
def sub(fmt,cov=0,tuples=0,body=b''):
    if fmt==0: body=pair_body(body)
    return struct.pack('>III',12+len(body),cov|fmt,tuples)+body
def table(*subs,count=None,version=2):return struct.pack('>HHI',version,0,len(subs) if count is None else count)+b''.join(subs)
def lookup(vals):return struct.pack('>H',0)+b''.join(struct.pack('>H',x) for x in vals)
def fmt2_body(val):
    lo,ro,ao=28,38,48
    return struct.pack('>IIII',0,lo,ro,ao)+lookup([0,1,0,0])+lookup([0,0,1,0])+struct.pack('>hhhh',0,val,0,0)
def fmt6_body(val):
    ro,co,ao,vo=36,50,64,104
    body=bytearray(24);struct.pack_into('>III',body,8,ro,co,ao);struct.pack_into('>I',body,20,vo)
    row=lookup([0,2,5]);col=lookup([0,3,3]);arr=b''.join(struct.pack('>h',val if i==5 else i) for i in range(10));return bytes(body)+row+col+arr+bytes(16)
def f1_body(values,push=0x8000,eot_action=0):
    classes=struct.pack('>HHHHH',0,0,1,1,1);state_off=20+len(classes);entry_off=state_off+6;values_off=entry_off+18
    head=struct.pack('>IIII',3,20,state_off,entry_off)+struct.pack('>I',values_off)
    states=struct.pack('>HHH',0,1,2)
    entries=struct.pack('>HHH',0,0,eot_action)+struct.pack('>HHH',0,push,0xffff)+struct.pack('>HHH',0,0,0xffff)
    return head+classes+states+entries+b''.join(struct.pack('>h',v) for v in values)
base=[(1,10,100,20,30,0,0),(2,11,200,40,50,0,0)]
def gs(rows):return ';'.join(','.join(map(str,r)) for r in rows)
cases=[
 (table(sub(0,body=[(1,2,-5),(2,1,7)])),0,20,(10,11),gs(base)),
 (table(sub(0,cov=0x10000000,body=[(1,2,-5),(2,1,7)])),0,20,(10,11),gs(base)),
 (table(sub(0,cov=0x40000000,body=[(1,2,-5),(2,1,7)])),0,20,(10,11),gs(base)),
 (table(sub(0,cov=0xC0000000,body=[(1,2,-5),(2,1,7)])),1,20,(10,11),gs(base)),
 (table(sub(0,cov=0x80000000,body=[(1,2,-5)])),0,20,(10,11),gs(base)),
 (table(sub(2,body=fmt2_body(-13))),0,20,(10,11),gs(base)),
 (table(sub(6,body=fmt6_body(-17))),0,20,(10,11),gs(base)),
 (table(sub(1,body=f1_body([12,15]))),0,20,(10,11),gs(base)),
 (table(sub(1,cov=0x40000000,body=f1_body([-32767]))),0,20,(10,11),gs(base)),
 (table(sub(0,body=[(1,2,-5)])[:-2]),0,20,(10,11),gs(base)),
 (table(sub(0,body=[(1,2,-5)])),0,0,(10,11),gs(base)),
]
for data,rtl,budget,enabled,glyphs in cases:print(data.hex()+f'|{rtl}|{budget}|'+','.join(map(str,enabled))+'|'+glyphs)
PY
KERX_APPLY_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet --manifest-path crates/rune_font/golden/golden_aat_kerx_apply/Cargo.toml < "$work_dir/cases.txt" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" pixi run mojo build --target-accelerator=none --Werror -I crates -I port crates/rune_font/golden/golden_aat_kerx_apply/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/cases.txt" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched %s AAT kerx table-application cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
