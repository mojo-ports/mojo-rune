"""Step W3: clear a render target on WARP and read it back.

Path: a 4x4 R8G8B8A8_UNORM texture (DEFAULT heap, RENDER_TARGET state, ALLOW_RENDER_TARGET) gets an
RTV in a one-slot RTV heap. The command list clears it to (1, 0, 0, 1), transitions it to
COPY_SOURCE, and copies it into a 1 KiB READBACK buffer with a PLACED_FOOTPRINT whose RowPitch is
256 (the D3D12 row-pitch alignment). After the fence, every pixel must be (255, 0, 0, 255).

The render part of the step ("render through the warp_glass_fs workaround") is NOT here: that
shader is HLSL compiled by FXC in upstream rune-light (`dxbc.rs`), outside rune_gpu. This file
leaves a hook: `warp_clear_readback` takes no shader; a later step can add a pipeline and call
`ClearRenderTargetView` plus a draw in the same list.

Slots (from d3d12.h, recalled by the porter; UNTESTED ON WINDOWS):
- ID3D12Device: CreateDescriptorHeap 14, CreateRenderTargetView 20.
- ID3D12DescriptorHeap: GetCPUDescriptorHandleForHeapStart 9.
- ID3D12GraphicsCommandList: ClearRenderTargetView 48, CopyTextureRegion 16.
"""

from rune_gpu.dx12.loader import (
    BARRIER_TRANSITION,
    COPY_TYPE_PLACED_FOOTPRINT,
    COPY_TYPE_SUBRESOURCE_INDEX,
    DESC_HEAP_RTV,
    FLAG_ALLOW_RENDER_TARGET,
    FORMAT_R8G8B8A8_UNORM,
    HEAP_DEFAULT,
    HEAP_READBACK,
    STATE_COPY_DEST,
    STATE_COPY_SOURCE,
    STATE_RENDER_TARGET,
    Dx12Lib,
    c0,
    c2,
    c3,
    c4,
    c6,
    hr_text,
    r8,
    r64,
    release,
    ret_ptr,
    texture2d_desc,
    w32,
    w64,
    wf32,
    zeroed,
)
from rune_gpu.dx12.queue import (
    create_allocator,
    create_buffer,
    create_command_list,
    create_committed,
    create_fence,
    create_queue,
    iid_descriptor_heap,
    map_resource,
    submit_and_wait,
    unmap_resource,
)

comptime SLOT_DEV_CREATE_DESC_HEAP = 14
comptime SLOT_DEV_CREATE_RTV = 20
comptime SLOT_HEAP_CPU_START = 9
comptime SLOT_LIST_CLOSE = 9
comptime SLOT_LIST_COPY_TEXTURE = 16
comptime SLOT_LIST_BARRIER = 26
comptime SLOT_LIST_CLEAR_RTV = 48
comptime TEX_SIZE = 4
comptime ROW_PITCH = 256
comptime READBACK_BYTES = ROW_PITCH * TEX_SIZE


struct ClearResult(Movable):
    """Result of W3. `stage` names the failing call ("ok" when every pixel matched)."""

    var stage: String
    var hr: Int32
    var pixels_checked: Int
    var mismatches: Int

    def __init__(out self):
        self.stage = "not run"
        self.hr = -1
        self.pixels_checked = 0
        self.mismatches = 0


def _texture_copy_location(res: Int, kind: UInt32, footprint_offset: Int) -> Int:
    """`D3D12_TEXTURE_COPY_LOCATION` (48 bytes): resource, type, then the union at offset 16.

    `kind` is COPY_TYPE_SUBRESOURCE_INDEX (union holds the subresource index at 16, zero here) or
    COPY_TYPE_PLACED_FOOTPRINT (union holds the footprint: Offset 16, Format 24, Width 28,
    Height 32, Depth 36, RowPitch 40).
    """
    var loc = zeroed(48)
    w64(loc, res)
    w32(loc + 8, kind)
    if kind == COPY_TYPE_PLACED_FOOTPRINT:
        w64(loc + 16, footprint_offset)
        w32(loc + 24, FORMAT_R8G8B8A8_UNORM)
        w32(loc + 28, UInt32(TEX_SIZE))
        w32(loc + 32, UInt32(TEX_SIZE))
        w32(loc + 36, UInt32(1))
        w32(loc + 40, UInt32(ROW_PITCH))
    return loc


def _transition_barrier(res: Int, before: UInt32, after: UInt32) -> Int:
    """`D3D12_RESOURCE_BARRIER` (32 bytes) with one transition on subresource 0."""
    var b = zeroed(32)
    w32(b + 0, BARRIER_TRANSITION)
    w64(b + 8, res)
    w32(b + 16, UInt32(0))
    w32(b + 20, before)
    w32(b + 24, after)
    return b


def warp_clear_readback(lib: Dx12Lib, dev: Int) -> ClearResult:
    """W3: clear to red, copy to READBACK with row pitch 256, compare the 4x4 pixels."""
    var r = ClearResult()
    if not lib.ok() or dev == 0:
        return r^
    var hr = Int32(0)

    var queue = create_queue(dev, hr)
    if queue == 0:
        r.stage = "CreateCommandQueue"
        r.hr = hr
        return r^

    var tex = create_committed(
        dev,
        HEAP_DEFAULT,
        texture2d_desc(TEX_SIZE, TEX_SIZE, FORMAT_R8G8B8A8_UNORM, FLAG_ALLOW_RENDER_TARGET),
        STATE_RENDER_TARGET,
        hr,
    )
    if tex == 0:
        r.stage = "CreateCommittedResource(texture)"
        r.hr = hr
        return r^

    # RTV heap: type RTV, one descriptor, no shader-visible flag.
    var heap_desc = zeroed(16)
    w32(heap_desc + 0, DESC_HEAP_RTV)
    w32(heap_desc + 4, UInt32(1))
    var heap_slot = zeroed(8)
    hr = c3(dev, SLOT_DEV_CREATE_DESC_HEAP, heap_desc, iid_descriptor_heap(), heap_slot)
    if hr != 0:
        r.stage = "CreateDescriptorHeap"
        r.hr = hr
        return r^
    var heap = r64(heap_slot)
    var rtv = ret_ptr(heap, SLOT_HEAP_CPU_START)

    hr = c3(dev, SLOT_DEV_CREATE_RTV, tex, 0, rtv)
    if hr != 0:
        r.stage = "CreateRenderTargetView"
        r.hr = hr
        return r^

    var readback = create_buffer(dev, HEAP_READBACK, READBACK_BYTES, STATE_COPY_DEST, hr)
    if readback == 0:
        r.stage = "CreateCommittedResource(readback)"
        r.hr = hr
        return r^

    var allocator = create_allocator(dev, hr)
    if allocator == 0:
        r.stage = "CreateCommandAllocator"
        r.hr = hr
        return r^
    var list = create_command_list(dev, allocator, hr)
    if list == 0:
        r.stage = "CreateCommandList"
        r.hr = hr
        return r^
    var fence = create_fence(dev, hr)
    if fence == 0:
        r.stage = "CreateFence"
        r.hr = hr
        return r^

    var colour = zeroed(16)
    wf32(colour + 0, Float32(1.0))
    wf32(colour + 4, Float32(0.0))
    wf32(colour + 8, Float32(0.0))
    wf32(colour + 12, Float32(1.0))
    hr = c4(list, SLOT_LIST_CLEAR_RTV, rtv, colour, 0, 0)
    if hr != 0:
        r.stage = "ClearRenderTargetView"
        r.hr = hr
        return r^

    hr = c2(list, SLOT_LIST_BARRIER, 1, _transition_barrier(tex, STATE_RENDER_TARGET, STATE_COPY_SOURCE))
    if hr != 0:
        r.stage = "ResourceBarrier"
        r.hr = hr
        return r^

    hr = c6(
        list,
        SLOT_LIST_COPY_TEXTURE,
        _texture_copy_location(readback, COPY_TYPE_PLACED_FOOTPRINT, 0),
        0,
        0,
        0,
        _texture_copy_location(tex, COPY_TYPE_SUBRESOURCE_INDEX, 0),
        0,
    )
    if hr != 0:
        r.stage = "CopyTextureRegion"
        r.hr = hr
        return r^

    hr = c0(list, SLOT_LIST_CLOSE)
    if hr != 0:
        r.stage = "Close"
        r.hr = hr
        return r^

    hr = submit_and_wait(lib, queue, list, fence, 1, hr)
    if hr != 0:
        r.stage = "ExecuteCommandLists/Signal/wait"
        r.hr = hr
        return r^

    var px = map_resource(readback, hr)
    if px == 0:
        r.stage = "Map(readback)"
        r.hr = hr
        return r^
    for y in range(TEX_SIZE):
        for x in range(TEX_SIZE):
            var at = px + y * ROW_PITCH + x * 4
            r.pixels_checked += 1
            if r8(at) != 255 or r8(at + 1) != 0 or r8(at + 2) != 0 or r8(at + 3) != 255:
                r.mismatches += 1
    unmap_resource(readback)

    release(fence)
    release(list)
    release(allocator)
    release(readback)
    release(heap)
    release(tex)
    release(queue)
    r.stage = "ok" if r.mismatches == 0 else "mismatch"
    r.hr = 0
    return r^


def clear_status(r: ClearResult) -> String:
    return "stage=" + r.stage + " hr=" + hr_text(r.hr) + " pixels=" + String(r.pixels_checked) + " mismatches=" + String(r.mismatches)
