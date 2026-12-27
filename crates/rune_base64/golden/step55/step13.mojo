# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-base64/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Golden driver for the step-13 case set plus slice APIs. Rust side: scratchpad/step55/s13/src/main.rs.
from rune_base64.codec import Engine, STANDARD, STANDARD_NO_PAD, URL_SAFE, URL_SAFE_NO_PAD


def _hex[o: ImmOrigin](bytes: Span[UInt8, o]) -> String:
    var digits = "0123456789abcdef".as_bytes()
    var result = String()
    for byte in bytes:
        result.append(Codepoint(unsafe_unchecked_codepoint=UInt32(digits[Int(byte >> 4)])))
        result.append(Codepoint(unsafe_unchecked_codepoint=UInt32(digits[Int(byte & 15)])))
    return result


def _decode[o: ImmOrigin](engine: Engine, input: Span[UInt8, o]):
    try:
        var bytes = engine.decode(input)
        print(String("ok ", _hex(Span(bytes))))
    except:
        print("error")
    var v: List[UInt8] = [1, 2, 3]
    try:
        engine.decode_vec(input, v)
        print(String("vec ok ", _hex(Span(v))))
    except err:
        print(String("vec error ", String(err), " len", len(v)))
    var est = engine.decoded_len_estimate(len(input))
    var buf = List[UInt8](length=est, fill=0x5A)
    try:
        var n = engine.decode_slice(input, buf)
        print(String("slice ok ", n, " ", _hex(buf[0:n])))
    except err:
        print(String("slice error ", String(err)))
    if est > 0:
        var small = List[UInt8](length=est - 1, fill=0x5A)
        try:
            var n = engine.decode_slice(input, small)
            print(String("small ok ", n))
        except err:
            print(String("small error ", String(err)))


def _encode_slice[o: ImmOrigin](engine: Engine, input: Span[UInt8, o]):
    var n = engine.encoded_len(len(input)).value()
    var buf = List[UInt8](length=n, fill=0xAA)
    try:
        var w = engine.encode_slice(input, buf)
        var text = String()
        for i in range(w):
            text.append(Codepoint(unsafe_unchecked_codepoint=UInt32(buf[i])))
        print(String("encslice ok ", w, " ", text))
    except err:
        print("encslice error OutputSliceTooSmall")
    if n > 0:
        var small = List[UInt8](length=n - 1, fill=0xAA)
        try:
            var w = engine.encode_slice(input, small)
            print(String("encsmall ok ", w))
        except err:
            print("encsmall error OutputSliceTooSmall")


def main():
    var engines: List[Engine] = [STANDARD, STANDARD_NO_PAD, URL_SAFE, URL_SAFE_NO_PAD]
    var corpus = List[UInt8]()
    for i in range(4096):
        corpus.append(UInt8((i * 73 + i // 16) % 256))
    var lens = List[Int]()
    for n in range(261):
        lens.append(n)
    var large_lens: List[Int] = [511, 512, 513, 1023, 1024, 1025, 4096]
    for n in large_lens:
        lens.append(n)
    var symbols: List[UInt8] = [65, 66, 43, 47, 45, 95, 61, 32, 33, 0, 255]
    var reference: List[UInt8] = [251, 255, 0, 32, 247]
    for engine in engines:
        for n in lens:
            var encoded = engine.encode(Span(corpus)[:n])
            print(String("encode ", encoded))
            _encode_slice(engine, Span(corpus)[:n])
            _decode(engine, encoded.as_bytes())
        var total = 1
        for size in range(5):
            for seed in range(total):
                var code = seed
                var input = List[UInt8]()
                for _ in range(size):
                    input.append(symbols[code % len(symbols)])
                    code //= len(symbols)
                _decode(engine, Span(input))
            total *= len(symbols)
        var nominal = engine.encode(Span(reference))
        for i in range(len(nominal.as_bytes())):
            for byte in range(256):
                var mutated = List[UInt8]()
                for j in range(len(nominal.as_bytes())):
                    mutated.append(UInt8(byte) if i == j else nominal.as_bytes()[j])
                _decode(engine, Span(mutated))
