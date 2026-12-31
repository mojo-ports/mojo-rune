"""Steps W1 to W3 check: WARP adapter and device, buffer round trip, clear and readback.

Run: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port crates/rune_gpu/tests/test_dx12_warp.mojo

On macOS and Linux there is no DX12: the test checks the pure parts (GUID bytes, the
"not run" paths) and prints that W1 to W3 are UNTESTED ON WINDOWS and were skipped.
On Windows it runs W1, then W2 and W3 when W1 gives a WARP device, and raises on any failure.
"""

from rune_gpu.dx12.clear import clear_status, warp_clear_readback
from rune_gpu.dx12.loader import Dx12Lib, new_guid, r8
from rune_gpu.dx12.queue import round_trip_status, warp_buffer_round_trip
from rune_gpu.dx12.warp import iid_id3d12_device, open_warp_device, w1_status


def _check_guid_layout() raises:
    """IID_ID3D12Device in memory: Data1 LE, Data2 LE, Data3 LE, Data4 in written order."""
    var g = iid_id3d12_device()
    var want = [0xF1, 0x19, 0x98, 0x18, 0xB6, 0x1D, 0x57, 0x4B, 0xBE, 0x54, 0x18, 0x21, 0x33, 0x9B, 0x85, 0xF7]
    for i in range(16):
        if Int(r8(g + i)) != want[i]:
            raise Error("GUID byte " + String(i) + " is " + String(Int(r8(g + i))) + ", want " + String(want[i]))
    var h = new_guid(0x0, 0x0, 0x0, 0x0)
    for i in range(16):
        if r8(h + i) != 0:
            raise Error("zero GUID not zero at byte " + String(i))
    print("GUID layout: ok")


def main() raises:
    _check_guid_layout()

    var lib = Dx12Lib()
    if not lib.ok():
        # Not Windows (or a DLL is missing): nothing runs. The "not run" paths must say so.
        var w = open_warp_device(lib)
        if w.device != 0 or w.hr_factory != -1:
            raise Error("W1 ran without DX12 libraries")
        var rt = warp_buffer_round_trip(lib, 0)
        var cl = warp_clear_readback(lib, 0)
        if rt.stage != "not run" or cl.stage != "not run":
            raise Error("W2 or W3 ran without DX12 libraries")
        print("W1 SKIP: no DX12 libraries on this target (untested on Windows)")
        print("W2 SKIP: no DX12 libraries on this target (untested on Windows)")
        print("W3 SKIP: no DX12 libraries on this target (untested on Windows)")
        print("DX12 WARP W1 to W3: compile and not-run paths PASS; runtime untested on Windows")
        return

    # Windows path. Untested on Windows: no run exists yet.
    var w = open_warp_device(lib)
    print("W1:", w1_status(w))
    if w.device == 0:
        raise Error("W1 failed: no D3D12 device from WARP")
    if not w.is_warp():
        raise Error("W1 failed: enumerated adapter is not WARP")
    print("W1 PASS")

    var rt = warp_buffer_round_trip(lib, w.device)
    print("W2:", round_trip_status(rt))
    if rt.stage != "ok":
        raise Error("W2 failed at " + rt.stage)
    print("W2 PASS")

    var cl = warp_clear_readback(lib, w.device)
    print("W3:", clear_status(cl))
    if cl.stage != "ok":
        raise Error("W3 failed at " + cl.stage)
    print("W3 PASS")
