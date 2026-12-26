# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-avif-parse/src/error.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""AVIF parse limits, error constructors and the box budget.

Errors are raised as `Error(<Rust Debug text of AvifError>)`, e.g. `Error('InvalidBox("msg")')`,
`Error("UnexpectedEof")`. `OutOfMemory` is never raised (allocation is not fallible in Mojo).
"""

comptime DEFAULT_MAX_BOX_DEPTH: Int = 32
comptime DEFAULT_MAX_BOX_COUNT: Int = 4096
comptime DEFAULT_MAX_ITEMS: Int = 4096
comptime DEFAULT_MAX_PROPERTIES: Int = 4096
comptime DEFAULT_MAX_ASSOCIATIONS: Int = 16384
comptime DEFAULT_MAX_EXTENTS: Int = 4096
comptime DEFAULT_MAX_REFERENCES: Int = 16384
comptime DEFAULT_MAX_ITEM_BYTES: Int = 256 * 1024 * 1024
comptime DEFAULT_MAX_METADATA_BYTES: Int = 16 * 1024 * 1024
comptime DEFAULT_MAX_GRID_TILES: Int = 4096


def err_msg(variant: String, msg: String) -> Error:
    return Error(variant + '("' + msg + '")')


def err_invalid_signature(msg: String) -> Error:
    return err_msg("InvalidSignature", msg)


def err_invalid_box(msg: String) -> Error:
    return err_msg("InvalidBox", msg)


def err_missing_box(name: String) -> Error:
    return err_msg("MissingBox", name)


def err_duplicate_box(name: String) -> Error:
    return err_msg("DuplicateBox", name)


def err_invalid_location(msg: String) -> Error:
    return err_msg("InvalidLocation", msg)


def err_invalid_reference(msg: String) -> Error:
    return err_msg("InvalidReference", msg)


def err_unsupported(msg: String) -> Error:
    return err_msg("Unsupported", msg)


def err_limit(msg: String) -> Error:
    return err_msg("LimitExceeded", msg)


@fieldwise_init
struct ParseLimits(Copyable, ImplicitlyCopyable):
    var max_box_depth: Int
    var max_box_count: Int
    var max_items: Int
    var max_properties: Int
    var max_associations: Int
    var max_extents: Int
    var max_references: Int
    var max_item_bytes: Int
    var max_metadata_bytes: Int
    var max_grid_tiles: Int
    var ignore_oversized_icc: Bool

    @staticmethod
    def new() -> ParseLimits:
        return ParseLimits(
            DEFAULT_MAX_BOX_DEPTH,
            DEFAULT_MAX_BOX_COUNT,
            DEFAULT_MAX_ITEMS,
            DEFAULT_MAX_PROPERTIES,
            DEFAULT_MAX_ASSOCIATIONS,
            DEFAULT_MAX_EXTENTS,
            DEFAULT_MAX_REFERENCES,
            DEFAULT_MAX_ITEM_BYTES,
            DEFAULT_MAX_METADATA_BYTES,
            DEFAULT_MAX_GRID_TILES,
            False,
        )


struct BoxBudget(Copyable):
    var max_depth: Int
    var remaining_boxes: Int

    def __init__(out self, limits: ParseLimits):
        self.max_depth = limits.max_box_depth
        self.remaining_boxes = limits.max_box_count

    def enter(mut self, depth: Int) raises:
        if depth >= self.max_depth:
            raise Error("MaxDepthExceeded")
        if self.remaining_boxes == 0:
            raise Error("MaxBoxCountExceeded")
        self.remaining_boxes -= 1
