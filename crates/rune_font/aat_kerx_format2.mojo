# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/kerx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""AAT kerx format-2 row/column lookup and signed pair value."""

from rune_font.aat_lookup_format0 import aat_lookup_format0_u16
from rune_font.aat_lookup_format2 import aat_lookup_format2_u16
from rune_font.aat_lookup_format4 import aat_lookup_format4_u16
from rune_font.aat_lookup_format6 import aat_lookup_format6_u16
from rune_font.aat_lookup_format8 import aat_lookup_format8_u16
from rune_font.aat_lookup_format10 import aat_lookup_format10_u16


def _kerx2_lookup(table:Span[UInt8,_],gid:UInt16)->UInt16:
    if len(table)<2:return 0
    var fmt=(UInt16(table[0])<<8)|UInt16(table[1])
    if fmt==0:
        var v=aat_lookup_format0_u16(table,gid)
        if v:return v.value()
    elif fmt==2:
        var v=aat_lookup_format2_u16(table,gid)
        if v:return v.value()
    elif fmt==4:
        var v=aat_lookup_format4_u16(table,gid)
        if v:return v.value()
    elif fmt==6:
        var v=aat_lookup_format6_u16(table,gid)
        if v:return v.value()
    elif fmt==8:
        var v=aat_lookup_format8_u16(table,gid)
        if v:return v.value()
    elif fmt==10:
        var v=aat_lookup_format10_u16(table,gid)
        if v:return v.value()
    return 0


def aat_kerx_format2_pair(sub:Span[UInt8,_],left:UInt16,right:UInt16)->Optional[Int32]:
    if len(sub)<28:return Optional[Int32]()
    var left_off=(UInt32(sub[16])<<24)|(UInt32(sub[17])<<16)|(UInt32(sub[18])<<8)|UInt32(sub[19])
    var right_off=(UInt32(sub[20])<<24)|(UInt32(sub[21])<<16)|(UInt32(sub[22])<<8)|UInt32(sub[23])
    var array_off=(UInt32(sub[24])<<24)|(UInt32(sub[25])<<16)|(UInt32(sub[26])<<8)|UInt32(sub[27])
    if left_off>UInt32(len(sub)) or right_off>UInt32(len(sub)) or array_off>UInt32(len(sub)):
        return Optional[Int32]()
    var left_idx=UInt32(_kerx2_lookup(sub[Int(left_off):],left))
    var right_idx=UInt32(_kerx2_lookup(sub[Int(right_off):],right))
    var idx=left_idx+right_idx
    var at=UInt64(array_off)+UInt64(idx)*2
    if at+2>UInt64(len(sub)):
        return Optional[Int32]()
    return Int32(Int16((UInt16(sub[Int(at)])<<8)|UInt16(sub[Int(at)+1])))
