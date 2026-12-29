from rune_core.blake3.mod import Hasher
from rune_image.cache.svg_fonts import SvgFontSnapshot


def bytes_of(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def ramp(seed: UInt8) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(32):
        out.append(seed * UInt8(31) + UInt8(i))
    return out^


def filled(value: UInt8) -> List[UInt8]:
    var out = List[UInt8]()
    for _ in range(32):
        out.append(value)
    return out^


def digest_of(snapshot: SvgFontSnapshot, prefix: List[UInt8]) -> String:
    var hasher = Hasher()
    hasher.update(prefix)
    snapshot.mix_hash(hasher)
    return hasher.finalize().to_hex()


def main():
    var prefix = bytes_of("rune-image cache key prefix")
    print("empty", digest_of(SvgFontSnapshot.empty(), prefix))
    print("zero_digest", digest_of(SvgFontSnapshot.from_digest(filled(0)), prefix))
    print("ramp7", digest_of(SvgFontSnapshot.from_digest(ramp(7)), prefix))
    print("ff", digest_of(SvgFontSnapshot.from_digest(filled(255)), List[UInt8]()))
    print("ramp7_no_prefix", digest_of(SvgFontSnapshot.from_digest(ramp(7)), List[UInt8]()))
