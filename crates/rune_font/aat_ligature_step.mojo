# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/morx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""One bounded AAT ligature action accumulation and optional ligature lookup step."""

from rune_font.aat_ligature_action import aat_ligature_action_at


@fieldwise_init
struct AatLigatureStep(Copyable, ImplicitlyCopyable):
    var ligature_index: UInt32
    var has_ligature_glyph: Bool
    var ligature_glyph: UInt16
    var is_last: Bool
    var is_store: Bool


def aat_ligature_step(
    action_data: Span[UInt8, _], action_index: Int, gid: UInt16,
    components: Span[UInt8, _], ligatures: Span[UInt8, _],
    current_ligature_index: UInt32,
) -> Optional[AatLigatureStep]:
    var action=aat_ligature_action_at(action_data,action_index,gid,components)
    if not action:
        return Optional[AatLigatureStep]()
    var component=UInt32(action.value().component_value)
    if current_ligature_index>0xFFFFFFFF-component:
        return Optional[AatLigatureStep]()
    var next_index=current_ligature_index+component
    var has_glyph=action.value().is_last or action.value().is_store
    var ligature_glyph:UInt16=0
    if has_glyph:
        var offset=UInt64(next_index)*2
        if offset+2>UInt64(len(ligatures)):
            return Optional[AatLigatureStep]()
        ligature_glyph=(UInt16(ligatures[Int(offset)])<<8)|UInt16(ligatures[Int(offset)+1])
    return AatLigatureStep(next_index,has_glyph,ligature_glyph,action.value().is_last,action.value().is_store)
