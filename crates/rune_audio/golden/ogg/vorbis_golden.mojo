# Golden driver: Mojo side of the Vorbis sine-fixture comparison (Rust side: scratchpad ogg_golden_rs).
# Prints packet sizes, stream headers, per-packet frame counts and the f32 bit pattern of every
# decoded sample, in the same text format as the Rust driver. Diff with python3 -I.
from std.memory import bitcast
from std.pathlib import Path

from rune_audio.error import DecodeLimits
from rune_audio.ogg.mod import OggPacketReader
from rune_audio.vorbis.mod import vorbis_from_headers

comptime SINE_VORBIS_PATH: String = "upstream/src/crates/rune/tests/fixtures/sine-vorbis.ogg"


def main() raises:
    var file = Path(SINE_VORBIS_PATH).read_bytes()
    var ogg = OggPacketReader(file^, DecodeLimits.default())
    var packets = List[List[UInt8]]()
    while True:
        var pkt = ogg.next_packet()
        if not pkt:
            break
        packets.append(pkt.value().data.copy())
    print("packets", len(packets))
    for i in range(len(packets)):
        print("pkt", i, len(packets[i]))

    var dec = vorbis_from_headers(packets[0].copy(), packets[1].copy(), packets[2].copy())
    print("rate", dec.sample_rate_hz(), "ch", dec.channel_count(), "bs0", dec.blocksize_0, "bs1", dec.blocksize_1)
    var pcm = List[Float32]()
    for i in range(3, len(packets)):
        var f = dec.decode_packet(packets[i].copy(), pcm)
        print("frames", i - 3, f)
    for i in range(len(pcm)):
        var bits = bitcast[DType.uint32](pcm[i])
        print("s", i, bits)
