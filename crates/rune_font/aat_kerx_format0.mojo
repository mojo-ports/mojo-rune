# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/kerx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Binary search for one pair in an AAT kerx format-0 body."""

def aat_kerx_format0_pair(body: Span[UInt8, _], left: UInt16, right: UInt16) -> Optional[Int32]:
    if len(body)<16:
        return Optional[Int32]()
    var n_pairs=(UInt32(body[0])<<24)|(UInt32(body[1])<<16)|(UInt32(body[2])<<8)|UInt32(body[3])
    if n_pairs==0 or UInt64(16)+UInt64(n_pairs)*6>UInt64(len(body)):
        return Optional[Int32]()
    var needle=(UInt32(left)<<16)|UInt32(right)
    var lo:UInt64=0
    var hi=UInt64(n_pairs)
    while lo<hi:
        var mid=lo+(hi-lo)//2
        var offset=16+Int(mid)*6
        var key=(UInt32(body[offset])<<24)|(UInt32(body[offset+1])<<16)|(UInt32(body[offset+2])<<8)|UInt32(body[offset+3])
        if key<needle:
            lo=mid+1
        elif key>needle:
            hi=mid
        else:
            return Int32(Int16((UInt16(body[offset+4])<<8)|UInt16(body[offset+5])))
    return Optional[Int32]()
