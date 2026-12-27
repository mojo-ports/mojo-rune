# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-avif-parse/src/boxes/meta.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`meta` box parsing: hdlr, pitm, iloc, iinf/infe, iref, iprp (ipco/ipma), idat.

`Meta` stores everything in parallel lists; lookups return indices (-1 when absent). Sorting of iloc/iinf
entries is an insertion sort (keys are unique when it matters; duplicates are rejected afterwards, as in Rust).
"""

from rune_avif_parse.avif_error import (
    BoxBudget,
    ParseLimits,
    err_invalid_box,
    err_unsupported,
    err_limit,
    err_missing_box,
    err_duplicate_box,
    err_invalid_reference,
)
from rune_avif_parse.avif_reader import (
    Span,
    BoxIter,
    RawBox,
    read_u8,
    read_u16,
    read_u32,
    read_fourcc,
    read_cstr,
    read_var_u64,
    split_fullbox,
    is_plain_container,
    validate_nested_container,
    HDLR,
    PITM,
    ILOC,
    IINF,
    INFE,
    IREF,
    IPRP,
    IPCO,
    IPMA,
    IDAT,
    META,
    PICT,
    AUXL,
    PREM,
    DIMG,
    is_derived_image,
    U64_MAX,
)
from rune_avif_parse.avif_props import Property, PropKind, parse_property


enum ConstructionMethod(Copyable, ImplicitlyCopyable, Equatable):
    case File
    case Idat
    case Item


@fieldwise_init
struct ItemExtent(Copyable, ImplicitlyCopyable):
    var offset: UInt64
    var has_length: Bool
    var length: UInt64


@fieldwise_init
struct ItemLocation(Copyable, ImplicitlyCopyable):
    var item_id: Int
    var method: ConstructionMethod
    var extent_start: Int
    var extent_count: Int


@fieldwise_init
struct ItemInfo(Copyable, ImplicitlyCopyable):
    var item_id: Int
    var protection_index: Int
    var item_type: Int


@fieldwise_init
struct ItemReference(Copyable, ImplicitlyCopyable):
    var kind: Int
    var from_id: Int
    var to_id: Int


@fieldwise_init
struct PropertyAssociation(Copyable, ImplicitlyCopyable):
    var item_id: Int
    var property_index: Int
    var essential: Bool


struct Meta(Copyable):
    var primary_item_id: Int
    var locations: List[ItemLocation]
    var extents: List[ItemExtent]
    var items: List[ItemInfo]
    var references: List[ItemReference]
    var properties: List[Property]
    var associations: List[PropertyAssociation]
    var has_idat: Bool
    var idat: Span

    def __init__(out self):
        self.primary_item_id = 0
        self.locations = List[ItemLocation]()
        self.extents = List[ItemExtent]()
        self.items = List[ItemInfo]()
        self.references = List[ItemReference]()
        self.properties = List[Property]()
        self.associations = List[PropertyAssociation]()
        self.has_idat = False
        self.idat = Span(0, 0)

    def item_info(self, item_id: Int) -> Int:
        var lo = 0
        var hi = len(self.items)
        while lo < hi:
            var mid = (lo + hi) // 2
            var k = self.items[mid].item_id
            if k == item_id:
                return mid
            if k < item_id:
                lo = mid + 1
            else:
                hi = mid
        return -1

    def item_location(self, item_id: Int) -> Int:
        var lo = 0
        var hi = len(self.locations)
        while lo < hi:
            var mid = (lo + hi) // 2
            var k = self.locations[mid].item_id
            if k == item_id:
                return mid
            if k < item_id:
                lo = mid + 1
            else:
                hi = mid
        return -1

    def find_alpha_item(self, primary_id: Int) -> Int:
        """Returns the alpha item id, or -1."""
        for i in range(len(self.references)):
            var r = self.references[i]
            if r.kind == AUXL and r.to_id == primary_id and self.has_alpha_aux(r.from_id):
                return r.from_id
        return -1

    def has_prem_ref(self, color_id: Int, alpha_id: Int) -> Bool:
        for i in range(len(self.references)):
            var r = self.references[i]
            if r.kind == PREM and r.from_id == color_id and r.to_id == alpha_id:
                return True
        return False

    def has_derived_items(self) -> Bool:
        for i in range(len(self.items)):
            if is_derived_image(self.items[i].item_type):
                return True
        for i in range(len(self.references)):
            if self.references[i].kind == DIMG:
                return True
        return False

    def has_alpha_aux(self, item_id: Int) -> Bool:
        for i in range(len(self.associations)):
            var a = self.associations[i]
            if a.item_id == item_id and a.property_index < len(self.properties):
                if self.properties[a.property_index].kind == PropKind.AuxAlpha:
                    return True
        return False


def parse_meta(
    bytes: List[UInt8],
    payload: Span,
    file_offset: UInt64,
    depth: Int,
    mut budget: BoxBudget,
    limits: ParseLimits,
) raises -> Meta:
    var fb = split_fullbox(bytes, payload)
    if fb.version != 0 or fb.flags != 0:
        raise err_unsupported("unsupported meta header")
    var child_base = file_offset + 4
    var it = BoxIter(fb.body, child_base, depth)
    var meta = Meta()
    var has_handler = False
    var has_pitm = False
    var has_iloc = False
    var has_iinf = False
    var has_iref = False
    var has_iprp = False
    var has_idat = False
    while True:
        var nb = it.next_box(bytes, budget)
        if not nb[0]:
            break
        var b = nb[1]
        if b.kind == HDLR:
            if has_handler:
                raise err_duplicate_box("hdlr")
            parse_hdlr(bytes, b.payload)
            has_handler = True
        elif b.kind == PITM:
            if has_pitm:
                raise err_duplicate_box("pitm")
            meta.primary_item_id = parse_pitm(bytes, b.payload)
            has_pitm = True
        elif b.kind == ILOC:
            if has_iloc:
                raise err_duplicate_box("iloc")
            parse_iloc(bytes, b.payload, limits, meta)
            has_iloc = True
        elif b.kind == IINF:
            if has_iinf:
                raise err_duplicate_box("iinf")
            meta.items = parse_iinf(bytes, b.payload, b.file_offset, depth + 1, budget, limits)
            has_iinf = True
        elif b.kind == IREF:
            if has_iref:
                raise err_duplicate_box("iref")
            meta.references = parse_iref(bytes, b.payload, b.file_offset, depth + 1, budget, limits)
            has_iref = True
        elif b.kind == IPRP:
            if has_iprp:
                raise err_duplicate_box("iprp")
            parse_iprp(bytes, b.payload, b.file_offset, depth + 1, budget, limits, meta)
            has_iprp = True
        elif b.kind == IDAT:
            if has_idat:
                raise err_duplicate_box("idat")
            has_idat = True
            meta.has_idat = True
            meta.idat = b.payload
        elif b.kind == META:
            var inner = split_fullbox(bytes, b.payload)
            validate_nested_container(bytes, inner.body, b.file_offset + 4, depth + 1, budget)
            raise err_invalid_box("nested meta box")
        elif is_plain_container(b.kind):
            validate_nested_container(bytes, b.payload, b.file_offset, depth + 1, budget)
    if not has_pitm:
        raise err_missing_box("pitm")
    if not has_iloc:
        raise err_missing_box("iloc")
    return meta^


def parse_hdlr(bytes: List[UInt8], payload: Span) raises:
    var fb = split_fullbox(bytes, payload)
    if fb.version != 0 or fb.flags != 0:
        raise err_unsupported("unsupported hdlr header")
    if fb.body.len() < 20:
        raise Error("UnexpectedEof")
    var d = fb.body
    _ = read_u32(bytes, d)
    var handler_type = read_fourcc(bytes, d)
    if handler_type != PICT:
        raise err_unsupported("hdlr handler_type must be 'pict'")


def parse_pitm(bytes: List[UInt8], payload: Span) raises -> Int:
    var fb = split_fullbox(bytes, payload)
    if fb.flags != 0:
        raise err_unsupported("unsupported pitm flags")
    var d = fb.body
    var id: Int
    if fb.version == 0:
        id = read_u16(bytes, d)
    elif fb.version == 1:
        id = read_u32(bytes, d)
    else:
        raise err_unsupported("unsupported pitm version")
    if not d.is_empty():
        raise err_invalid_box("trailing bytes in pitm box")
    return id


def iloc_field_size(nibble: Int) raises -> Int:
    if nibble == 0 or nibble == 4 or nibble == 8:
        return nibble
    raise err_invalid_box("invalid iloc field size (expected 0, 4, or 8)")


def add_u64_checked(a: UInt64, b: UInt64) raises -> UInt64:
    if a > U64_MAX - b:
        raise Error("IntegerOverflow")
    return a + b


def parse_iloc(bytes: List[UInt8], payload: Span, limits: ParseLimits, mut meta: Meta) raises:
    var fb = split_fullbox(bytes, payload)
    if fb.version > 2 or fb.flags != 0:
        raise err_unsupported("unsupported iloc header")
    var d = fb.body
    var b0 = read_u8(bytes, d)
    var b1 = read_u8(bytes, d)
    var offset_size = iloc_field_size(b0 >> 4)
    var length_size = iloc_field_size(b0 & 0x0F)
    var base_offset_size = iloc_field_size(b1 >> 4)
    var index_size = 0
    if fb.version != 0:
        index_size = iloc_field_size(b1 & 0x0F)
    var item_count: Int
    if fb.version < 2:
        item_count = read_u16(bytes, d)
    else:
        item_count = read_u32(bytes, d)
    if item_count > limits.max_items:
        raise err_limit("iloc item count exceeds limit")
    var id_bytes = 2 if fb.version < 2 else 4
    var method_bytes = 0 if fb.version == 0 else 2
    var min_item = id_bytes + method_bytes + 2 + base_offset_size + 2
    if item_count > d.len() // min_item:
        raise Error("UnexpectedEof")
    var extent_bytes = index_size + offset_size + length_size
    var locations = List[ItemLocation]()
    var extents = List[ItemExtent]()
    for _ in range(item_count):
        var item_id: Int
        if fb.version < 2:
            item_id = read_u16(bytes, d)
        else:
            item_id = read_u32(bytes, d)
        var method = ConstructionMethod.File
        if fb.version != 0:
            var m = read_u16(bytes, d) & 0x0F
            if m == 0:
                method = ConstructionMethod.File
            elif m == 1:
                method = ConstructionMethod.Idat
            elif m == 2:
                method = ConstructionMethod.Item
            else:
                raise err_invalid_box("invalid iloc construction method")
        var data_ref = read_u16(bytes, d)
        if method == ConstructionMethod.File and data_ref != 0:
            raise err_unsupported("external iloc data references are not supported")
        var base_offset = read_var_u64(bytes, d, base_offset_size)
        var extent_count = read_u16(bytes, d)
        if extent_bytes == 0 and extent_count > 1:
            raise err_limit("iloc repeated full-resource extents")
        if extent_bytes > 0 and extent_count > d.len() // extent_bytes:
            raise Error("UnexpectedEof")
        var next_extents = len(extents) + extent_count
        if next_extents > limits.max_extents:
            raise err_limit("iloc extent count exceeds limit")
        var extent_start = len(extents)
        for _ in range(extent_count):
            _ = read_var_u64(bytes, d, index_size)
            var extent_offset = read_var_u64(bytes, d, offset_size)
            var extent_length = read_var_u64(bytes, d, length_size)
            var offset = add_u64_checked(base_offset, extent_offset)
            if length_size == 0 or extent_length == 0:
                extents.append(ItemExtent(offset, False, 0))
            else:
                _ = add_u64_checked(offset, extent_length)
                extents.append(ItemExtent(offset, True, extent_length))
        locations.append(ItemLocation(item_id, method, extent_start, extent_count))
    if not d.is_empty():
        raise err_invalid_box("trailing bytes in iloc box")
    for i in range(1, len(locations)):
        var j = i
        while j > 0 and locations[j].item_id < locations[j - 1].item_id:
            locations.swap_elements(j, j - 1)
            j -= 1
    for i in range(len(locations) - 1):
        if locations[i].item_id == locations[i + 1].item_id:
            raise err_invalid_box("duplicate item_id in iloc box")
    meta.locations = locations^
    meta.extents = extents^


def parse_iinf(
    bytes: List[UInt8],
    payload: Span,
    file_offset: UInt64,
    depth: Int,
    mut budget: BoxBudget,
    limits: ParseLimits,
) raises -> List[ItemInfo]:
    var fb = split_fullbox(bytes, payload)
    if fb.flags != 0:
        raise err_unsupported("unsupported iinf flags")
    var d = fb.body
    var entry_count: Int
    var count_bytes: UInt64
    if fb.version == 0:
        entry_count = read_u16(bytes, d)
        count_bytes = 2
    elif fb.version == 1:
        entry_count = read_u32(bytes, d)
        count_bytes = 4
    else:
        raise err_unsupported("unsupported iinf version")
    if entry_count > limits.max_items:
        raise err_limit("iinf entry count exceeds limit")
    if entry_count > d.len() // 12:
        raise Error("UnexpectedEof")
    var child_base = file_offset + 4 + count_bytes
    var it = BoxIter(d, child_base, depth)
    var items = List[ItemInfo]()
    while True:
        var nb = it.next_box(bytes, budget)
        if not nb[0]:
            break
        var b = nb[1]
        if b.kind != INFE:
            raise err_invalid_box("unexpected non-infe child in iinf box")
        if len(items) == entry_count:
            raise err_invalid_box("iinf contains more infe boxes than entry_count")
        items.append(parse_infe(bytes, b.payload))
    if len(items) != entry_count:
        raise err_invalid_box("iinf entry_count does not match infe box count")
    for i in range(1, len(items)):
        var j = i
        while j > 0 and items[j].item_id < items[j - 1].item_id:
            items.swap_elements(j, j - 1)
            j -= 1
    for i in range(len(items) - 1):
        if items[i].item_id == items[i + 1].item_id:
            raise err_invalid_box("duplicate item_id in iinf box")
    return items^


def parse_infe(bytes: List[UInt8], payload: Span) raises -> ItemInfo:
    var fb = split_fullbox(bytes, payload)
    var d = fb.body
    var item_id: Int
    if fb.version == 2:
        item_id = read_u16(bytes, d)
    elif fb.version == 3:
        item_id = read_u32(bytes, d)
    else:
        raise err_unsupported("unsupported infe version (expected 2 or 3)")
    var protection_index = read_u16(bytes, d)
    var item_type = read_fourcc(bytes, d)
    _ = read_cstr(bytes, d)
    return ItemInfo(item_id, protection_index, item_type)


def parse_iref(
    bytes: List[UInt8],
    payload: Span,
    file_offset: UInt64,
    depth: Int,
    mut budget: BoxBudget,
    limits: ParseLimits,
) raises -> List[ItemReference]:
    var fb = split_fullbox(bytes, payload)
    if fb.version > 1 or fb.flags != 0:
        raise err_unsupported("unsupported iref header")
    var id_bytes = 2 if fb.version == 0 else 4
    var it = BoxIter(fb.body, file_offset + 4, depth)
    var refs = List[ItemReference]()
    while True:
        var nb = it.next_box(bytes, budget)
        if not nb[0]:
            break
        var b = nb[1]
        var d = b.payload
        var from_id: Int
        if fb.version == 0:
            from_id = read_u16(bytes, d)
        else:
            from_id = read_u32(bytes, d)
        var count = read_u16(bytes, d)
        if count > d.len() // id_bytes:
            raise Error("UnexpectedEof")
        var next_len = len(refs) + count
        if next_len > limits.max_references:
            raise err_limit("iref reference count exceeds limit")
        for _ in range(count):
            var to_id: Int
            if fb.version == 0:
                to_id = read_u16(bytes, d)
            else:
                to_id = read_u32(bytes, d)
            if from_id == to_id:
                raise err_invalid_reference("self-referential iref entry")
            refs.append(ItemReference(b.kind, from_id, to_id))
        if not d.is_empty():
            raise err_invalid_box("trailing bytes in iref entry")
    return refs^


def parse_iprp(
    bytes: List[UInt8],
    payload: Span,
    file_offset: UInt64,
    depth: Int,
    mut budget: BoxBudget,
    limits: ParseLimits,
    mut meta: Meta,
) raises:
    var it = BoxIter(payload, file_offset, depth)
    var has_props = False
    var properties = List[Property]()
    var associations = List[PropertyAssociation]()
    while True:
        var nb = it.next_box(bytes, budget)
        if not nb[0]:
            break
        var b = nb[1]
        if b.kind == IPCO:
            if has_props:
                raise err_duplicate_box("ipco")
            properties = parse_ipco(bytes, b.payload, b.file_offset, depth + 1, budget, limits)
            has_props = True
        elif b.kind == IPMA:
            parse_ipma(bytes, b.payload, limits, associations)
        else:
            raise err_invalid_box("unexpected child box in iprp")
    for i in range(len(associations)):
        if associations[i].property_index >= len(properties):
            raise err_invalid_box("ipma property index out of range")
    meta.properties = properties^
    meta.associations = associations^


def parse_ipco(
    bytes: List[UInt8],
    payload: Span,
    file_offset: UInt64,
    depth: Int,
    mut budget: BoxBudget,
    limits: ParseLimits,
) raises -> List[Property]:
    var it = BoxIter(payload, file_offset, depth)
    var props = List[Property]()
    while True:
        var nb = it.next_box(bytes, budget)
        if not nb[0]:
            break
        var b = nb[1]
        if len(props) >= limits.max_properties:
            raise err_limit("ipco property count exceeds limit")
        props.append(parse_property(bytes, b.kind, b.payload, limits))
    return props^


def parse_ipma(
    bytes: List[UInt8], payload: Span, limits: ParseLimits, mut associations: List[PropertyAssociation]
) raises:
    var fb = split_fullbox(bytes, payload)
    if fb.version > 1:
        raise err_unsupported("unsupported ipma version")
    var large_index = (fb.flags & 1) != 0
    var d = fb.body
    var entry_count = read_u32(bytes, d)
    var min_entry = 3 if fb.version == 0 else 5
    if entry_count > limits.max_associations:
        raise err_limit("ipma entry count exceeds limit")
    if entry_count > d.len() // min_entry:
        raise Error("UnexpectedEof")
    var assoc_bytes = 2 if large_index else 1
    for _ in range(entry_count):
        var item_id: Int
        if fb.version == 0:
            item_id = read_u16(bytes, d)
        else:
            item_id = read_u32(bytes, d)
        var assoc_count = read_u8(bytes, d)
        if assoc_count > d.len() // assoc_bytes:
            raise Error("UnexpectedEof")
        var next_len = len(associations) + assoc_count
        if next_len > limits.max_associations:
            raise err_limit("ipma association count exceeds limit")
        for _ in range(assoc_count):
            var essential: Bool
            var prop_index: Int
            if large_index:
                var raw = read_u16(bytes, d)
                essential = (raw & 0x8000) != 0
                prop_index = raw & 0x7FFF
            else:
                var raw = read_u8(bytes, d)
                essential = (raw & 0x80) != 0
                prop_index = raw & 0x7F
            if prop_index != 0:
                associations.append(PropertyAssociation(item_id, prop_index - 1, essential))
    if not d.is_empty():
        raise err_invalid_box("trailing bytes in ipma box")
