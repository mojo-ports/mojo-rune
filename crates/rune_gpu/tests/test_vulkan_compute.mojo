"""Step V4 check: Vulkan compute dispatch of a fixed SPIR-V module, 256 elements, read back.

Each output element must equal its input plus 7 (input is 0 .. 255).

Run: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port crates/rune_gpu/tests/test_vulkan_compute.mojo
If no Vulkan loader can be opened, the test prints a skip message and exits 0.
A loader that opens but reports no device or fails a call, or any element that differs,
is a failure.
On macOS the loader is libvulkan.1.dylib or libMoltenVK.dylib (set RUNE_VULKAN_LIB to override).
Windows branch: untested on Windows (no Vulkan driver in the guest VM).
"""

from rune_gpu.vulkan.compute import ELEMENTS, ADDEND, compute_add_seven
from rune_gpu.vulkan.loader import VulkanLoader


def main() raises:
    var loader = VulkanLoader()
    if not loader.ok():
        print("V4 SKIPPED: no Vulkan loader found (tried libvulkan.1.dylib, libMoltenVK.dylib; set RUNE_VULKAN_LIB to a path). Not a failure.")
        return

    var r = compute_add_seven(loader)
    print("devices=", r.device_count, " queue_family=", r.queue_family, " elements=", r.elements, " mismatches=", r.mismatches)
    if not r.ok:
        raise Error("V4 failed: " + r.message)
    print("V4 PASS: compute dispatch of a fixed SPIR-V module, out[i] == in[i] + 7 for", ELEMENTS, "elements (addend", ADDEND, ")")
