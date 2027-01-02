# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/atlas/sparse/backing.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints stable sparse atlas transitions for comparison with the Rust driver."""

from rune_text_raster.atlas.mod import Atlas, AtlasBacking
from rune_text_raster.atlas.sparse import DrainResult, SparsePage, UploadRect


def _mask_line(label: String, bytes: List[UInt8]):
    var output = label + " " + String(len(bytes))
    for byte in bytes:
        output += " " + String(Int(byte))
    print(output)


def _upload_line(
    label: String, mut result: DrainResult, show_full: Bool = False
):
    var output = label
    if show_full:
        output += " " + String(Int(result.did_full))
    output += " " + String(Int(result.non_append))
    output += " " + String(len(result.batches))
    var batch_lines = List[String]()
    while len(result.batches) > 0:
        var batch = result.batches.pop()
        var total = 0
        for byte in batch.bytes:
            total += Int(byte)
        batch_lines.append(
            " "
            + String(batch.x)
            + " "
            + String(batch.y)
            + " "
            + String(batch.w)
            + " "
            + String(batch.h)
            + " "
            + String(total)
        )
    for i in range(len(batch_lines) - 1, -1, -1):
        output += batch_lines[i]
    print(output)


def main() raises:
    var atlas = Atlas.new()
    var mask = List[UInt8](length=6, fill=0)
    mask[1] = 10
    mask[2] = 20
    mask[4] = 30
    mask[5] = 40
    atlas.write_cpu_fill(
        0, (UInt32(1), UInt32(1), UInt32(3), UInt32(2)), mask.copy()
    )
    var cpu_copy = atlas.copy_mask_bytes(0, 1, 1, 3, 2)
    _mask_line("C", cpu_copy.take())
    atlas.set_backing(AtlasBacking.Gpu)
    var gpu_copy = atlas.copy_mask_bytes(0, 1, 1, 3, 2)
    _mask_line("G", gpu_copy.take())
    var drained = atlas.drain_sparse_uploads(0, False)
    _upload_line("D", drained)
    atlas.set_backing(AtlasBacking.Cpu)
    var restored = atlas.copy_mask_bytes(0, 1, 1, 3, 2)
    _mask_line("R", restored.take())

    var gpu = Atlas.new()
    gpu.set_backing(AtlasBacking.Gpu)
    var pixels = List[UInt8](length=4, fill=0)
    pixels[0] = 10
    pixels[1] = 20
    pixels[2] = 30
    pixels[3] = 40
    var maybe_glyph = gpu.put(2, 2, pixels, 0, 2)
    var glyph = maybe_glyph.take()
    var mask_copy = gpu.copy_mask_bytes(
        Int(glyph.page),
        UInt32(glyph.x),
        UInt32(glyph.y),
        UInt32(glyph.w),
        UInt32(glyph.h),
    )
    _mask_line(
        "P",
        mask_copy.take(),
    )
    var result = gpu.drain_sparse_uploads(0, False)
    _upload_line("Q", result)

    var coalesced = Atlas.new()
    coalesced.set_backing(AtlasBacking.Gpu)
    var first = List[UInt8]()
    first.append(1)
    first.append(2)
    first.append(3)
    first.append(4)
    var second = List[UInt8]()
    second.append(5)
    second.append(6)
    second.append(7)
    second.append(8)
    var first_glyph = coalesced.put(2, 2, first, 0, 2)
    _ = first_glyph.take()
    var second_glyph = coalesced.put(2, 2, second, 0, 2)
    _ = second_glyph.take()
    var coalesced_result = coalesced.drain_sparse_uploads(0, False)
    _upload_line("C2", coalesced_result)

    var sparse = SparsePage()
    var nine = List[UInt8]()
    nine.append(9)
    var seven = List[UInt8]()
    seven.append(7)
    sparse.push(4, 1, 1, 1, False, nine)
    sparse.push(1, 1, 1, 1, False, seven)
    var full_result = sparse.drain_uploads(True)
    _upload_line("F", full_result, True)
