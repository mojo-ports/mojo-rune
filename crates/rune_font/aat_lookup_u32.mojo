# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""AAT SFNT lookup table reader for widened u32 values."""

def _lu16(data:Span[UInt8,_],off:Int)->Optional[UInt16]:
    if off<0 or off+2>len(data):return Optional[UInt16]()
    return (UInt16(data[off])<<8)|UInt16(data[off+1])
def _lu32(data:Span[UInt8,_],off:Int)->Optional[UInt32]:
    if off<0 or off+4>len(data):return Optional[UInt32]()
    return (UInt32(data[off])<<24)|(UInt32(data[off+1])<<16)|(UInt32(data[off+2])<<8)|UInt32(data[off+3])
def _lu_decode(data:Span[UInt8,_],off:Int,unit:Int)->Optional[UInt32]:
    if unit!=1 and unit!=2 and unit!=4:return Optional[UInt32]()
    if off<0 or off+unit>len(data):return Optional[UInt32]()
    var value:UInt32=0
    for i in range(unit):value=(value<<8)|UInt32(data[off+i])
    return value
def _lu_binary_records(data:Span[UInt8,_],min_unit:Int)->Tuple[Int,Int]:
    if len(data)<12:return Tuple(0,0)
    var unit_value=_lu16(data,2)
    var declared_value=_lu16(data,4)
    if not unit_value or not declared_value:return Tuple(0,0)
    var unit=Int(unit_value.value())
    var declared=Int(declared_value.value())
    if unit<min_unit:return Tuple(0,0)
    return Tuple(unit,min(declared,(len(data)-12)//unit))
def _lu_segment(data:Span[UInt8,_],gid:UInt16,unit:Int,count:Int)->Int:
    var lo=0;var hi=count
    while lo<hi:
        var mid=lo+(hi-lo)//2
        var last=_lu16(data,12+mid*unit).value()
        if last<gid:lo=mid+1
        else:hi=mid
    if lo>=count:return -1
    var base=12+lo*unit
    var last=_lu16(data,base).value()
    var first=_lu16(data,base+2).value()
    if gid<first or gid>last:return -1
    return lo


def aat_lookup_u32(data:Span[UInt8,_],gid:UInt16)->Optional[UInt32]:
    if gid==0xFFFF:return Optional[UInt32]()
    var fmt_value=_lu16(data,0)
    if not fmt_value:return Optional[UInt32]()
    var fmt=fmt_value.value()
    if fmt==0:
        return _lu32(data,2+Int(gid)*4)
    elif fmt==2:
        var hdr=_lu_binary_records(data,8)
        var idx=_lu_segment(data,gid,hdr[0],hdr[1])
        if idx<0:return Optional[UInt32]()
        return _lu32(data,12+idx*hdr[0]+4)
    elif fmt==4:
        var hdr=_lu_binary_records(data,6)
        var idx=_lu_segment(data,gid,hdr[0],hdr[1])
        if idx<0:return Optional[UInt32]()
        var base=12+idx*hdr[0]
        var first=_lu16(data,base+2).value()
        var array_off=Int(_lu16(data,base+4).value())
        return _lu32(data,array_off+Int(gid-first)*4)
    elif fmt==6:
        var hdr=_lu_binary_records(data,6)
        var count=hdr[1];var unit=hdr[0]
        var lo=0;var hi=count
        while lo<hi:
            var mid=lo+(hi-lo)//2
            var key=_lu16(data,12+mid*unit).value()
            if key<gid:lo=mid+1
            elif key>gid:hi=mid
            else:return _lu32(data,12+mid*unit+2)
        return Optional[UInt32]()
    elif fmt==8:
        var first=_lu16(data,2)
        var count=_lu16(data,4)
        if not first or not count or gid<first.value() or Int(gid-first.value())>=Int(count.value()):return Optional[UInt32]()
        return UInt32(_lu16(data,6+Int(gid-first.value())*2).value())
    elif fmt==10:
        var unit=_lu16(data,2)
        var first=_lu16(data,4)
        var count=_lu16(data,6)
        if not unit or not first or not count:return Optional[UInt32]()
        if gid<first.value() or Int(gid-first.value())>=Int(count.value()):return Optional[UInt32]()
        return _lu_decode(data,8+Int(gid-first.value())*Int(unit.value()),Int(unit.value()))
    return Optional[UInt32]()
