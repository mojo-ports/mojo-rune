import struct, sys
def box(t, payload): return struct.pack('>I', 8+len(payload)) + t + payload
def fbox(t, v, f, payload): return box(t, bytes([v]) + f.to_bytes(3,'big') + payload)
def pitm(i): return fbox(b'pitm', 0, 0, struct.pack('>H', i))
def irot(a): return box(b'irot', bytes([a]))
def imir(a): return box(b'imir', bytes([a]))
def ipma0(entries):  # entries: (item, [props 1-based])
    body = struct.pack('>I', len(entries))
    for item, props in entries:
        body += struct.pack('>H', item) + bytes([len(props)]) + bytes(props)
    return fbox(b'ipma', 0, 0, body)
def ipma1_16(entries):
    body = struct.pack('>I', len(entries))
    for item, props in entries:
        body += struct.pack('>I', item) + bytes([len(props)]) + b''.join(struct.pack('>H', p | 0x8000 if False else p) for p in props)
    return fbox(b'ipma', 1, 1, body)
def iprp(props, ipma): return box(b'iprp', box(b'ipco', b''.join(props)) + ipma)
def meta(children): return fbox(b'meta', 0, 0, b''.join(children))
ftyp = box(b'ftyp', b'avif\x00\x00\x00\x00avifmif1')
cases = {}
cases['irot1'] = ftyp + meta([pitm(1), iprp([irot(1)], ipma0([(1,[1])]))])
cases['irot1_imir1'] = ftyp + meta([pitm(1), iprp([irot(1), imir(1)], ipma0([(1,[1,2])]))])
cases['imir0'] = ftyp + meta([pitm(1), iprp([imir(0)], ipma0([(1,[1])]))])
cases['imir1_irot1'] = ftyp + meta([pitm(1), iprp([imir(1), irot(1)], ipma0([(1,[1,2])]))])
cases['irot3_imir0'] = ftyp + meta([pitm(1), iprp([irot(3), imir(0)], ipma0([(1,[1,2])]))])
cases['irot2_irot2'] = ftyp + meta([pitm(1), iprp([irot(2), irot(2)], ipma0([(1,[1,2])]))])
cases['other_item'] = ftyp + meta([pitm(1), iprp([irot(1)], ipma0([(2,[1])]))])
cases['no_assoc_prop'] = ftyp + meta([pitm(1), iprp([box(b'colr', b'xyz')], ipma0([(1,[1])]))])
cases['ipma_v1_flags1'] = ftyp + meta([pitm(1), iprp([irot(2), imir(1)], ipma1_16([(1,[1,2])]))])
cases['irot_bad_size'] = ftyp + meta([pitm(1), iprp([box(b'irot', b'\x01\x02')], ipma0([(1,[1])]))])
cases['no_meta'] = ftyp
cases['no_pitm'] = ftyp + meta([iprp([irot(1)], ipma0([(1,[1])]))])
cases['two_meta'] = ftyp + meta([pitm(1)]) + meta([pitm(1)])
cases['size_zero_meta'] = ftyp + (struct.pack('>I',0) + b'meta' + bytes([0,0,0,0]) + pitm(1) + iprp([irot(1)], ipma0([(1,[1])])))
_b = bytes([0,0,0,0]) + pitm(1) + iprp([irot(1)], ipma0([(1,[1])]))
cases['largesize_meta'] = ftyp + struct.pack('>I',1) + b'meta' + struct.pack('>Q', 16+len(_b)) + _b
cases['truncated'] = cases['irot1_imir1'][:-5]
cases['size_2_box'] = ftyp + bytes([0,0,0,2]) + b'free'
cases['uuid_box'] = ftyp + meta([pitm(1), box(b'uuid', b'\x00'*16 + b'payload'), iprp([imir(1)], ipma0([(1,[1])]))])
cases['empty'] = b''
for k, v in cases.items():
    print(k, v.hex())
