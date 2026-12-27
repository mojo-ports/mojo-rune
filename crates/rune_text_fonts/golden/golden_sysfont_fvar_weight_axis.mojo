# Rust-backed fixture cases from installed/sfnt.rs::parse_fvar_wght_axis.

@fieldwise_init
struct FvarWeightCase(Movable):
    var table: List[UInt8]
    var expected: Optional[Tuple[Float32, Float32]]


def _put_u16(mut data: List[UInt8], pos: Int, value: UInt16):
    data[pos] = UInt8(value >> UInt16(8))
    data[pos + 1] = UInt8(value & UInt16(0xFF))


def _push_u32(mut data: List[UInt8], value: UInt32):
    data.append(UInt8((value >> UInt32(24)) & UInt32(0xFF)))
    data.append(UInt8((value >> UInt32(16)) & UInt32(0xFF)))
    data.append(UInt8((value >> UInt32(8)) & UInt32(0xFF)))
    data.append(UInt8(value & UInt32(0xFF)))


def _fvar(tags: List[String], minimum: UInt32, maximum: UInt32) -> List[UInt8]:
    var data = List[UInt8](length=16, fill=0)
    _put_u16(data, 0, UInt16(1))
    _put_u16(data, 4, UInt16(16))
    _put_u16(data, 8, UInt16(len(tags)))
    _put_u16(data, 10, UInt16(20))
    for tag in tags:
        for byte in tag.as_bytes():
            data.append(byte)
        _push_u32(data, minimum)
        _push_u32(data, minimum)
        _push_u32(data, maximum)
        _push_u32(data, UInt32(0))
    return data^


def fvar_weight_axis_cases() -> List[FvarWeightCase]:
    var invalid_major = _fvar(["wght"], UInt32(0x00640000), UInt32(0x03840000))
    _put_u16(invalid_major, 0, UInt16(2))
    var too_small_axis = _fvar([], UInt32(0), UInt32(0))
    _put_u16(too_small_axis, 8, UInt16(1))
    _put_u16(too_small_axis, 10, UInt16(19))
    var truncated_axis = _fvar([], UInt32(0), UInt32(0))
    _put_u16(truncated_axis, 8, UInt16(1))
    return [
        FvarWeightCase(
            _fvar(["wdth", "wght"], UInt32(0x00640000), UInt32(0x03840000)),
            Optional[Tuple[Float32, Float32]]((Float32(100), Float32(900))),
        ),
        FvarWeightCase(_fvar(["wdth"], UInt32(0), UInt32(0)), Optional[Tuple[Float32, Float32]]()),
        FvarWeightCase(invalid_major^, Optional[Tuple[Float32, Float32]]()),
        FvarWeightCase(too_small_axis^, Optional[Tuple[Float32, Float32]]()),
        FvarWeightCase(truncated_axis^, Optional[Tuple[Float32, Float32]]()),
    ]
