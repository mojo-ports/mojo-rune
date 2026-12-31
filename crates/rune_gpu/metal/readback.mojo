# Metal device readback path (macOS). Not a line-by-line port: upstream readback lives in
# crates/rune-gpu/src/metal/resource.rs and metal/exports/resources.rs, which depend on the
# step 104 shared-types parts that are not ported yet. This file is the verified device round
# trip those parts build on: a shared-storage upload, a GPU blit copy, commit and wait, and a
# CPU read of the destination buffer.
"""Upload bytes into a `StorageModeShared` `MTLBuffer`, blit-copy them on the GPU into a second
shared buffer, wait for completion, and read the destination back on the CPU.

Deviations: no shader execution and no mapped-range async callbacks (`map_async` needs the
step 104.8 map state). `metal_map_async_read` is the synchronous stand-in for `map_async`: it
runs the readback, then reports the token, success and bytes in a `MapReadResult` instead of
invoking a callback. Errors raise `Error` instead of the upstream `Result`. Empty payloads
return an empty list without touching the device.
"""

from rune_objc.metal.mod import (
    MTLBuffer,
    MTLCommandBufferStatus,
    MTLDevice,
    MTLResourceOptions,
    create_system_default_device,
)
from rune_objc.retained import Retained


def _shared_buffer(device: Retained[MTLDevice], length: UInt) raises -> Retained[MTLBuffer]:
    var buffer = device[].new_buffer_with_length(length, MTLResourceOptions.StorageModeShared)
    if not buffer:
        raise Error("Metal: newBufferWithLength returned nil for " + String(length) + " bytes")
    return buffer.take()


def metal_device_name() raises -> String:
    """The default Metal device's name (the first step of the readback path)."""
    var device = create_system_default_device()
    if not device:
        raise Error("Metal: no default device")
    return device.take()[].name().to_string_utf8()


def metal_readback_roundtrip(payload: List[UInt8]) raises -> List[UInt8]:
    """Return `payload` after a full device round trip: CPU write, GPU blit copy, CPU read."""
    var count = len(payload)
    if count == 0:
        return List[UInt8]()

    var device_opt = create_system_default_device()
    if not device_opt:
        raise Error("Metal: no default device")
    var device = device_opt.take()

    var queue_opt = device[].new_command_queue()
    if not queue_opt:
        raise Error("Metal: newCommandQueue returned nil")
    var queue = queue_opt.take()

    var length = UInt(count)
    var source = _shared_buffer(device, length)
    var destination = _shared_buffer(device, length)

    # Shared storage: the CPU writes through `contents()` directly.
    var src_ptr = Pointer[UInt8, MutUntrackedOrigin](unsafe_from_address=source[].contents())
    for i in range(count):
        src_ptr[unsafe_offset=i] = payload[i]

    var command_opt = queue[].command_buffer()
    if not command_opt:
        raise Error("Metal: commandBuffer returned nil")
    var command = command_opt.take()

    var blit_opt = command[].blit_command_encoder()
    if not blit_opt:
        raise Error("Metal: blitCommandEncoder returned nil")
    var blit = blit_opt.take()
    blit[].copy_from_buffer_to_buffer(source[], 0, destination[], 0, length)
    blit[].end_encoding()

    command[].commit()
    command[].wait_until_completed()
    if command[].status() != MTLCommandBufferStatus.Completed:
        raise Error("Metal: command buffer did not complete")

    # Completed shared-storage writes are visible to the CPU after the wait.
    var dst_ptr = Pointer[UInt8, MutUntrackedOrigin](unsafe_from_address=destination[].contents())
    var out = List[UInt8](capacity=count)
    for i in range(count):
        out.append(dst_ptr[unsafe_offset=i])
    return out^


struct MapReadResult(Movable):
    """Outcome of `metal_map_async_read`: the caller's token, whether the map succeeded, the
    error text when it did not, and a copy of the mapped bytes."""

    var token: Int
    var ok: Bool
    var error: String
    var bytes: List[UInt8]

    def __init__(out self, token: Int, ok: Bool, var error: String, var bytes: List[UInt8]):
        self.token = token
        self.ok = ok
        self.error = error^
        self.bytes = bytes^


def metal_map_async_read(payload: List[UInt8], token: Int) -> MapReadResult:
    """Map `payload` for reading through the Metal readback path and report the result with
    `token`. Device failures are returned as `ok == False` rather than raised."""
    try:
        var bytes = metal_readback_roundtrip(payload)
        return MapReadResult(token, True, String(), bytes^)
    except e:
        return MapReadResult(token, False, String(e), List[UInt8]())
