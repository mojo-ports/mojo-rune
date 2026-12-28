# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/audit/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Zero-copy, fail-closed static audit views for OpenType `GDEF`, `GSUB`, `GPOS`,
`FeatureVariations`, and legacy `kern` tables.

Entry file. Mojo has no re-exports, so the submodules are imported directly:
`rune_font.audit.slice` (Bytes, Cursor, AuditSubtable, SequenceLookupRecord),
`rune_font.audit.arrays`, `rune_font.audit.layout` (Coverage, ClassDef, LookupFlag, GlyphClass,
ScriptList, FeatureList), `rune_font.audit.value`, `rune_font.audit.variations`,
`rune_font.audit.attach`, `rune_font.audit.context`, `rune_font.audit.gsub`,
`rune_font.audit.gpos`, `rune_font.audit.kern`. `Gdef` lives here, as in upstream.

Every parser and offset dereference rejects truncated headers, truncated arrays, out-of-bounds
or null non-nullable offsets, overflow, and unsupported formats with an `Error` (upstream
`FontError`, message text as `Display`), instead of substituting defaults.
"""
from rune_font.be import GDEF, ERR_UNSUPPORTED, ERR_EOF, invalid_table, u16_at, u32_at
from rune_font.hvar import ItemVariationStore
from rune_font.sfnt import FontRef
from rune_font.audit.slice import Bytes
from rune_font.audit.arrays import req_subtable, req_subtable_u32
from rune_font.audit.layout import ClassDef, Coverage, GlyphClass


struct Gdef(Copyable):
    """Fail-closed audit view of an OpenType `GDEF` table (versions 1.0, 1.2, and 1.3)."""

    var glyph_class_def_: Optional[ClassDef]
    var mark_attach_class_def_: Optional[ClassDef]
    var item_var_store_: Optional[ItemVariationStore]

    def __init__(
        out self,
        var glyph_class_def: Optional[ClassDef],
        var mark_attach_class_def: Optional[ClassDef],
        var item_var_store: Optional[ItemVariationStore],
    ):
        self.glyph_class_def_ = glyph_class_def^
        self.mark_attach_class_def_ = mark_attach_class_def^
        self.item_var_store_ = item_var_store^

    @staticmethod
    def parse(var data: Bytes) raises -> Gdef:
        """Parses and validates a `GDEF` table, eagerly validating `GlyphClassDef` and
        `MarkAttachClassDef` when present."""
        var err = invalid_table(GDEF)
        if data.len() < 12:
            raise err^
        var major = data.u16(0)
        if not major:
            raise err^
        if major.value() != 1:
            raise Error(ERR_UNSUPPORTED)
        var minor_opt = data.u16(2)
        var gcd_off = data.u16(4)
        if not minor_opt or not gcd_off:
            raise err^
        var minor = minor_opt.value()
        var glyph_class_def = Optional[ClassDef]()
        if gcd_off.value() != 0:
            glyph_class_def = Optional[ClassDef](ClassDef.parse(req_subtable(data, Int(gcd_off.value()), GDEF)))
        var mac_off = data.u16(10)
        if not mac_off:
            raise err^
        var mark_attach_class_def = Optional[ClassDef]()
        if mac_off.value() != 0:
            mark_attach_class_def = Optional[ClassDef](
                ClassDef.parse(req_subtable(data, Int(mac_off.value()), GDEF))
            )
        if minor >= 2:
            var mgs_off = data.u16(12)
            if not mgs_off:
                raise err^
            if mgs_off.value() != 0:
                var mgs = req_subtable(data, Int(mgs_off.value()), GDEF)
                var mgs_fmt = mgs.u16(0)
                if not mgs_fmt:
                    raise err^
                if mgs_fmt.value() != 1:
                    raise Error(ERR_UNSUPPORTED)
                var mgs_count = mgs.u16(2)
                if not mgs_count:
                    raise err^
                var count = Int(mgs_count.value())
                var offs_opt = mgs.slice(4, count * 4)
                if not offs_opt:
                    raise err^
                var offs = offs_opt.take()
                for i in range(count):
                    var cov_off = offs.u32(i * 4)
                    if not cov_off:
                        raise err^
                    var cov_sub = req_subtable_u32(mgs, cov_off.value(), GDEF)
                    try:
                        _ = Coverage.parse(cov_sub^)
                    except:
                        raise err^
        var item_var_store = Optional[ItemVariationStore]()
        if minor >= 3:
            var ivs_off = data.u32(14)
            if not ivs_off:
                raise err^
            if ivs_off.value() != 0:
                var ivs = req_subtable_u32(data, ivs_off.value(), GDEF)
                item_var_store = Optional[ItemVariationStore](
                    ItemVariationStore(ivs.to_list(), GDEF)
                )
        return Gdef(glyph_class_def^, mark_attach_class_def^, item_var_store^)

    @staticmethod
    def from_font(font: FontRef) raises -> Optional[Gdef]:
        """Parses the optional `GDEF` table from `font`, `None` when absent."""
        if not font.table_record(GDEF):
            return None
        var bytes = font.expect_table(GDEF)
        return Optional[Gdef](Gdef.parse(Bytes(bytes^)))

    def glyph_class_def(self) -> Optional[ClassDef]:
        return self.glyph_class_def_.copy()

    def mark_attach_class_def(self) -> Optional[ClassDef]:
        return self.mark_attach_class_def_.copy()

    def glyph_class(self, gid: UInt16) -> GlyphClass:
        if not self.glyph_class_def_:
            return GlyphClass.Unclassified
        return GlyphClass.from_raw(self.glyph_class_def_.value().get(gid))

    def is_mark(self, gid: UInt16) -> Bool:
        return self.glyph_class(gid) == GlyphClass.Mark

    def mark_class(self, gid: UInt16) -> UInt16:
        """`MarkAttachClassDef` value for `gid` (`0` when unassigned)."""
        if not self.mark_attach_class_def_:
            return 0
        return self.mark_attach_class_def_.value().get(gid)

    def has_item_var_store(self) -> Bool:
        return Bool(self.item_var_store_)

    def item_var_store(self) -> Optional[ItemVariationStore]:
        """Validated `GDEF` 1.3 `ItemVariationStore`, if present."""
        return self.item_var_store_.copy()
