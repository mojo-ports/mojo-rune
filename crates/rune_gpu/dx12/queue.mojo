"""Step W2: command queue, committed buffers, readback (upload, copy, fence, map).

The round trip: a 1 KiB UPLOAD buffer is written from the CPU, copied on the GPU into a 1 KiB
READBACK buffer with `CopyBufferRegion`, the queue runs the list, a fence signals value 1, and the
READBACK buffer is mapped and compared byte for byte with the pattern.

Slots (IDs from d3d12.h, recalled by the porter; UNTESTED ON WINDOWS):
- ID3D12Device: CreateCommandQueue 8, CreateCommandAllocator 9, CreateCommandList 12,
  CreateDescriptorHeap 14, CreateRenderTargetView 20, CreateCommittedResource 27, CreateFence 36.
- ID3D12CommandQueue: ExecuteCommandLists 10, Signal 14.
- ID3D12GraphicsCommandList: Close 9, CopyBufferRegion 15, CopyTextureRegion 16,
  ResourceBarrier 26, ClearRenderTargetView 48.
- ID3D12Resource: Map 8, Unmap 9. ID3D12Fence: GetCompletedValue 8.

Off Windows `warp_buffer_round_trip` returns stage "not run" with hr -1.
"""

from rune_gpu.dx12.loader import (
    HEAP_READBACK,
    HEAP_UPLOAD,
    STATE_COPY_DEST,
    STATE_GENERIC_READ,
    Dx12Lib,
    buffer_desc,
    c0,
    c2,
    c3,
    c4,
    c5,
    c6,
    c7,
    heap_properties,
    hr_text,
    new_guid,
    r8,
    r64,
    release,
    ret_u64,
    sleep_ms,
    w64,
    w8,
    zeroed,
)

comptime SLOT_DEV_CREATE_QUEUE = 8
comptime SLOT_DEV_CREATE_ALLOCATOR = 9
comptime SLOT_DEV_CREATE_CMDLIST = 12
comptime SLOT_DEV_CREATE_COMMITTED = 27
comptime SLOT_DEV_CREATE_FENCE = 36
comptime SLOT_Q_EXECUTE = 10
comptime SLOT_Q_SIGNAL = 14
comptime SLOT_LIST_CLOSE = 9
comptime SLOT_LIST_COPY_BUFFER = 15
comptime SLOT_LIST_BARRIER = 26
comptime SLOT_RES_MAP = 8
comptime SLOT_RES_UNMAP = 9
comptime SLOT_FENCE_COMPLETED = 8
comptime WAIT_SPIN_LIMIT = 10000
comptime ROUND_TRIP_BYTES = 1024


def iid_queue() -> Int:
    """IID_ID3D12CommandQueue {0ec870a6-5d7e-4c22-8cfc-5baae07616ed}."""
    return new_guid(0x0EC870A6, 0x5D7E, 0x4C22, 0x8CFC5BAAE07616ED)


def iid_allocator() -> Int:
    """IID_ID3D12CommandAllocator {6102dee4-af59-4b09-b999-b44d73f09b24}."""
    return new_guid(0x6102DEE4, 0xAF59, 0x4B09, 0xB999B44D73F09B24)


def iid_command_list() -> Int:
    """IID_ID3D12CommandList {7116d91c-e7e4-47ce-b8c6-ec8168f437e5}."""
    return new_guid(0x7116D91C, 0xE7E4, 0x47CE, 0xB8C6EC8168F437E5)


def iid_resource() -> Int:
    """IID_ID3D12Resource {696442be-a72e-4059-bc79-5b5c98040fad}."""
    return new_guid(0x696442BE, 0xA72E, 0x4059, 0xBC795B5C98040FAD)


def iid_fence() -> Int:
    """IID_ID3D12Fence {0a753dcf-c4d8-4b91-adf6-be5a60d95a76}."""
    return new_guid(0x0A753DCF, 0xC4D8, 0x4B91, 0xADF6BE5A60D95A76)


def iid_descriptor_heap() -> Int:
    """IID_ID3D12DescriptorHeap {8efb471d-616c-4f49-90f7-127bb763fa51}."""
    return new_guid(0x8EFB471D, 0x616C, 0x4F49, 0x90F7127BB763FA51)


def create_queue(dev: Int, mut hr: Int32) -> Int:
    """DIRECT command queue (`D3D12_COMMAND_QUEUE_DESC` is 16 zero bytes: type 0 = DIRECT)."""
    var desc = zeroed(16)
    var slot = zeroed(8)
    hr = c3(dev, SLOT_DEV_CREATE_QUEUE, desc, iid_queue(), slot)
    return r64(slot) if hr == 0 else 0


def create_allocator(dev: Int, mut hr: Int32) -> Int:
    """DIRECT command allocator."""
    var slot = zeroed(8)
    hr = c3(dev, SLOT_DEV_CREATE_ALLOCATOR, 0, iid_allocator(), slot)
    return r64(slot) if hr == 0 else 0


def create_command_list(dev: Int, allocator: Int, mut hr: Int32) -> Int:
    """DIRECT command list, created in the recording state (no Reset needed before use)."""
    var slot = zeroed(8)
    hr = c6(dev, SLOT_DEV_CREATE_CMDLIST, 0, 0, allocator, 0, iid_command_list(), slot)
    return r64(slot) if hr == 0 else 0


def create_fence(dev: Int, mut hr: Int32) -> Int:
    var slot = zeroed(8)
    hr = c4(dev, SLOT_DEV_CREATE_FENCE, 0, 0, iid_fence(), slot)
    return r64(slot) if hr == 0 else 0


def create_committed(dev: Int, heap_type: UInt32, desc: Int, state: UInt32, mut hr: Int32) -> Int:
    """`CreateCommittedResource` in the given heap with no clear value."""
    var slot = zeroed(8)
    hr = c7(
        dev,
        SLOT_DEV_CREATE_COMMITTED,
        heap_properties(heap_type),
        0,
        desc,
        Int(state),
        0,
        iid_resource(),
        slot,
    )
    return r64(slot) if hr == 0 else 0


def create_buffer(dev: Int, heap_type: UInt32, size: Int, state: UInt32, mut hr: Int32) -> Int:
    return create_committed(dev, heap_type, buffer_desc(size), state, hr)


def map_resource(res: Int, mut hr: Int32) -> Int:
    """`ID3D12Resource::Map(0, null, &data)`; returns the CPU address or 0."""
    var slot = zeroed(8)
    hr = c3(res, SLOT_RES_MAP, 0, 0, slot)
    return r64(slot) if hr == 0 else 0


def unmap_resource(res: Int):
    _ = c2(res, SLOT_RES_UNMAP, 0, 0)


def wait_fence(lib: Dx12Lib, fence: Int, value: Int) -> Int32:
    """Spin on `GetCompletedValue` with `Sleep(1)` between polls. Returns -2 after the spin limit."""
    var spins = 0
    while ret_u64(fence, SLOT_FENCE_COMPLETED) < value:
        if spins >= WAIT_SPIN_LIMIT:
            return Int32(-2)
        sleep_ms(lib, 1)
        spins += 1
    return Int32(0)


def submit_and_wait(lib: Dx12Lib, queue: Int, list: Int, fence: Int, value: Int, mut hr: Int32) -> Int32:
    """Close is the caller's job. Execute the one list, signal `value`, wait for it."""
    var lists = zeroed(8)
    w64(lists, list)
    hr = c2(queue, SLOT_Q_EXECUTE, 1, lists)
    if hr != 0:
        return hr
    hr = c2(queue, SLOT_Q_SIGNAL, fence, value)
    if hr != 0:
        return hr
    return wait_fence(lib, fence, value)


struct RoundTrip(Movable):
    """Result of W2. `stage` names the failing call ("ok" when the round trip matched)."""

    var stage: String
    var hr: Int32
    var bytes_checked: Int
    var mismatches: Int

    def __init__(out self):
        self.stage = "not run"
        self.hr = -1
        self.bytes_checked = 0
        self.mismatches = 0


def pattern_byte(i: Int) -> UInt8:
    return UInt8((i * 7 + 3) & 0xFF)


def warp_buffer_round_trip(lib: Dx12Lib, dev: Int) -> RoundTrip:
    """W2: queue, UPLOAD write, GPU copy to READBACK, fence, map and compare 1 KiB."""
    var r = RoundTrip()
    if not lib.ok() or dev == 0:
        return r^
    var hr = Int32(0)

    var queue = create_queue(dev, hr)
    if queue == 0:
        r.stage = "CreateCommandQueue"
        r.hr = hr
        return r^

    var upload = create_buffer(dev, HEAP_UPLOAD, ROUND_TRIP_BYTES, STATE_GENERIC_READ, hr)
    if upload == 0:
        r.stage = "CreateCommittedResource(upload)"
        r.hr = hr
        return r^
    var src = map_resource(upload, hr)
    if src == 0:
        r.stage = "Map(upload)"
        r.hr = hr
        return r^
    for i in range(ROUND_TRIP_BYTES):
        w8(src + i, pattern_byte(i))
    unmap_resource(upload)

    var readback = create_buffer(dev, HEAP_READBACK, ROUND_TRIP_BYTES, STATE_COPY_DEST, hr)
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

    hr = c5(list, SLOT_LIST_COPY_BUFFER, readback, 0, upload, 0, ROUND_TRIP_BYTES)
    if hr != 0:
        r.stage = "CopyBufferRegion"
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

    var dst = map_resource(readback, hr)
    if dst == 0:
        r.stage = "Map(readback)"
        r.hr = hr
        return r^
    r.bytes_checked = ROUND_TRIP_BYTES
    for i in range(ROUND_TRIP_BYTES):
        if r8(dst + i) != pattern_byte(i):
            r.mismatches += 1
    unmap_resource(readback)

    release(fence)
    release(list)
    release(allocator)
    release(readback)
    release(upload)
    release(queue)
    r.stage = "ok" if r.mismatches == 0 else "mismatch"
    r.hr = 0
    return r^


def round_trip_status(r: RoundTrip) -> String:
    return "stage=" + r.stage + " hr=" + hr_text(r.hr) + " bytes=" + String(r.bytes_checked) + " mismatches=" + String(r.mismatches)
