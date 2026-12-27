# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-codecs/src/gif/{mod,decode}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""GIF87a/89a header, extension, and streaming frame decoder.

`GifDecoder` owns its encoded bytes (covers both Rust's `GifDecoder<'a>` and `OwnedGifDecoder<B>`).
Failures latch as the error text.
"""

from rune_codecs.codecs_error import DecodeLimits, err_memory
from rune_codecs.codecs_gif_lzw import FrameSink, LZW_STATE_BYTES, LzwState, lzw_decode_into

comptime EXTENSION_INTRODUCER: UInt8 = 0x21
comptime IMAGE_SEPARATOR: UInt8 = 0x2C
comptime TRAILER: UInt8 = 0x3B
comptime EXT_PLAIN_TEXT: UInt8 = 0x01
comptime EXT_GRAPHIC_CONTROL: UInt8 = 0xF9
comptime EXT_APPLICATION: UInt8 = 0xFF


enum GifVersion(Copyable, ImplicitlyCopyable, Equatable):
    case Gif87a
    case Gif89a


enum DisposalMethod(Copyable, ImplicitlyCopyable, Equatable):
    case None_
    case Keep
    case Background
    case Previous

    def code(self) -> Int:
        match self:
            case DisposalMethod.None_:
                return 0
            case DisposalMethod.Keep:
                return 1
            case DisposalMethod.Background:
                return 2
            case DisposalMethod.Previous:
                return 3


union Repeat(Copyable):
    case Finite(Int)
    case Infinite()


struct GifInfo(Copyable):
    var version: GifVersion
    var width: Int
    var height: Int
    var global_color_table: Optional[List[UInt8]]
    """Flat RGB triplets."""
    var background_color_index: Int
    var pixel_aspect_ratio: Int
    var repeat: Repeat
    var icc_profile: Optional[List[UInt8]]

    def __init__(
        out self,
        version: GifVersion,
        width: Int,
        height: Int,
        var global_color_table: Optional[List[UInt8]],
        background_color_index: Int,
        pixel_aspect_ratio: Int,
    ):
        self.version = version
        self.width = width
        self.height = height
        self.global_color_table = global_color_table^
        self.background_color_index = background_color_index
        self.pixel_aspect_ratio = pixel_aspect_ratio
        self.repeat = Repeat.Finite(0)
        self.icc_profile = None


@fieldwise_init
struct GifFrameInfo(Copyable, ImplicitlyCopyable):
    var left: Int
    var top: Int
    var width: Int
    var height: Int
    var interlaced: Bool
    var delay: Int
    var dispose: DisposalMethod
    var transparent: Int
    """`-1` when the frame has no transparent index."""
    var has_local_color_table: Bool

    def delay_ms(self) -> Int:
        return self.delay * 10


struct GifFrame(Copyable):
    var info: GifFrameInfo
    var pixels: List[UInt8]

    def __init__(out self, info: GifFrameInfo, var pixels: List[UInt8]):
        self.info = info
        self.pixels = pixels^


def _le16(bytes: List[UInt8], off: Int) -> Int:
    return Int(bytes[off]) | (Int(bytes[off + 1]) << 8)


def read_color_table(
    bytes: List[UInt8], pos: Int, size_bits: Int, max_bytes: Int
) raises -> List[UInt8]:
    var entries = 1 << (size_bits + 1)
    var byte_len = entries * 3
    if byte_len > max_bytes:
        raise err_memory(byte_len, max_bytes)
    var end = pos + byte_len
    if end > len(bytes):
        raise Error("UnexpectedEof")
    var table = List[UInt8](capacity=byte_len)
    for i in range(pos, end):
        table.append(bytes[i])
    return table^


struct GifDecoder(Copyable):
    var bytes: List[UInt8]
    var pos: Int
    var limits: DecodeLimits
    var info: GifInfo
    var has_gce: Bool
    var gce_delay: Int
    var gce_dispose: DisposalMethod
    var gce_transparent: Int
    var lzw: Optional[LzwState]
    var finished: Bool
    var failed: Optional[String]

    def __init__(out self, var bytes: List[UInt8], limits: DecodeLimits) raises:
        """Parses the logical screen descriptor, optional global color table, and any leading
        extensions up to the first frame."""
        if len(bytes) < 13:
            raise Error("UnexpectedEof")
        var sig_ok87 = (
            bytes[0] == 71 and bytes[1] == 73 and bytes[2] == 70 and bytes[3] == 56
            and bytes[4] == 55 and bytes[5] == 97
        )
        var sig_ok89 = (
            bytes[0] == 71 and bytes[1] == 73 and bytes[2] == 70 and bytes[3] == 56
            and bytes[4] == 57 and bytes[5] == 97
        )
        if not (sig_ok87 or sig_ok89):
            raise Error("InvalidSignature")
        var version = GifVersion.Gif87a if sig_ok87 else GifVersion.Gif89a
        var width = _le16(bytes, 6)
        var height = _le16(bytes, 8)
        var packed = Int(bytes[10])
        var background = Int(bytes[11])
        var aspect = Int(bytes[12])
        _ = limits.check_dimensions(width, height)
        var pos = 13
        var gct = Optional[List[UInt8]](None)
        if packed & 0x80 != 0:
            gct = Optional[List[UInt8]](read_color_table(bytes, pos, packed & 7, limits.max_bytes))
            pos += (1 << ((packed & 7) + 1)) * 3
        self.info = GifInfo(version, width, height, gct^, background, aspect)
        self.pos = pos
        self.limits = limits
        self.has_gce = False
        self.gce_delay = 0
        self.gce_dispose = DisposalMethod.None_
        self.gce_transparent = -1
        self.lzw = None
        self.finished = False
        self.failed = None
        self.bytes = bytes^
        self._advance_to_block()

    def width(self) -> Int:
        return self.info.width

    def height(self) -> Int:
        return self.info.height

    def next_frame(mut self) raises -> Optional[GifFrame]:
        var pixels = List[UInt8]()
        var info = self.next_frame_into(pixels)
        if not info:
            return None
        return Optional[GifFrame](GifFrame(info.value(), pixels^))

    def next_frame_into(mut self, mut out: List[UInt8]) raises -> Optional[GifFrameInfo]:
        """Decodes the next frame's RGBA8 pixels into `out`; `None` at the end of the stream."""
        if self.failed:
            raise Error(self.failed.value())
        try:
            return self._next_frame_inner(out)
        except e:
            self.failed = Optional[String](String(e))
            raise e^

    def _next_frame_inner(mut self, mut out: List[UInt8]) raises -> Optional[GifFrameInfo]:
        if self.finished:
            return None
        self._advance_to_block()
        if self.finished:
            return None
        if self.pos >= len(self.bytes):
            raise Error("UnexpectedEof")
        if self.bytes[self.pos] != IMAGE_SEPARATOR:
            raise Error("InvalidChunk")
        self.pos += 1
        var desc_end = self.pos + 9
        if desc_end > len(self.bytes):
            raise Error("UnexpectedEof")
        var left = _le16(self.bytes, self.pos)
        var top = _le16(self.bytes, self.pos + 2)
        var width = _le16(self.bytes, self.pos + 4)
        var height = _le16(self.bytes, self.pos + 6)
        var packed = Int(self.bytes[self.pos + 8])
        self.pos = desc_end
        if (
            width == 0
            or height == 0
            or left + width > self.info.width
            or top + height > self.info.height
        ):
            raise Error("InvalidDimensions")
        var rgba_len = self.limits.check_image_bytes(width, height, 4)
        var has_local = packed & 0x80 != 0
        var interlaced = packed & 0x40 != 0

        var local_table = Optional[List[UInt8]](None)
        if has_local:
            local_table = Optional[List[UInt8]](
                read_color_table(self.bytes, self.pos, packed & 7, self.limits.max_bytes)
            )
            self.pos += (1 << ((packed & 7) + 1)) * 3
        var lut = List[UInt8](length=1024, fill=0)
        for i in range(256):
            lut[i * 4 + 3] = 255
        if local_table:
            ref t = local_table.value()
            for i in range(len(t) // 3):
                lut[i * 4] = t[i * 3]
                lut[i * 4 + 1] = t[i * 3 + 1]
                lut[i * 4 + 2] = t[i * 3 + 2]
        elif self.info.global_color_table:
            ref t = self.info.global_color_table.value()
            for i in range(len(t) // 3):
                lut[i * 4] = t[i * 3]
                lut[i * 4 + 1] = t[i * 3 + 1]
                lut[i * 4 + 2] = t[i * 3 + 2]
        else:
            raise Error("InvalidPalette")

        var had_gce = self.has_gce
        var delay = self.gce_delay
        var dispose = self.gce_dispose
        var transparent = self.gce_transparent if had_gce else -1
        self.has_gce = False
        if transparent >= 0:
            lut[transparent * 4] = 0
            lut[transparent * 4 + 1] = 0
            lut[transparent * 4 + 2] = 0
            lut[transparent * 4 + 3] = 0

        if self.pos >= len(self.bytes):
            raise Error("UnexpectedEof")
        var min_code_size = Int(self.bytes[self.pos])
        self.pos += 1

        if not self.lzw:
            if LZW_STATE_BYTES > self.limits.max_bytes:
                raise err_memory(LZW_STATE_BYTES, self.limits.max_bytes)
            self.lzw = Optional[LzwState](LzwState())

        out.clear()
        if interlaced:
            out.resize(rgba_len, 0)
        else:
            out.resize(unsafe_uninit_length=rgba_len)
        var sink = FrameSink(interlaced, width, height)
        self.pos = lzw_decode_into(
            self.lzw.value(), self.bytes, self.pos, min_code_size, sink, out, lut
        )
        return Optional[GifFrameInfo](
            GifFrameInfo(
                left,
                top,
                width,
                height,
                interlaced,
                delay if had_gce else 0,
                dispose if had_gce else DisposalMethod.None_,
                transparent,
                has_local,
            )
        )

    def _advance_to_block(mut self) raises:
        while True:
            if self.pos >= len(self.bytes):
                raise Error("UnexpectedEof")
            var b = self.bytes[self.pos]
            if b == IMAGE_SEPARATOR:
                return
            if b == TRAILER:
                self.pos += 1
                self.finished = True
                return
            if b == EXTENSION_INTRODUCER:
                self.pos += 1
                self._parse_extension()
            else:
                raise Error("InvalidChunk")

    def _parse_extension(mut self) raises:
        if self.pos >= len(self.bytes):
            raise Error("UnexpectedEof")
        var label = self.bytes[self.pos]
        self.pos += 1
        if label == EXT_GRAPHIC_CONTROL:
            var end = self.pos + 6
            if end > len(self.bytes):
                raise Error("UnexpectedEof")
            if self.bytes[self.pos] != 4 or self.bytes[self.pos + 5] != 0:
                raise Error("InvalidChunk")
            var packed = Int(self.bytes[self.pos + 1])
            self.gce_delay = _le16(self.bytes, self.pos + 2)
            self.gce_transparent = Int(self.bytes[self.pos + 4]) if packed & 1 != 0 else -1
            var d = (packed >> 2) & 7
            if d == 1:
                self.gce_dispose = DisposalMethod.Keep
            elif d == 2:
                self.gce_dispose = DisposalMethod.Background
            elif d == 3:
                self.gce_dispose = DisposalMethod.Previous
            else:
                self.gce_dispose = DisposalMethod.None_
            self.has_gce = True
            self.pos = end
        elif label == EXT_APPLICATION:
            self._parse_application_extension()
        elif label == EXT_PLAIN_TEXT:
            self.has_gce = False
            self._skip_sub_blocks()
        else:
            self._skip_sub_blocks()

    def _app_id_is(self, start: Int, n: Int, text: String) -> Bool:
        var tb = text.as_bytes()
        if n != len(tb):
            return False
        for i in range(n):
            if self.bytes[start + i] != tb[i]:
                return False
        return True

    def _parse_application_extension(mut self) raises:
        if self.pos >= len(self.bytes):
            raise Error("UnexpectedEof")
        var block_size = Int(self.bytes[self.pos])
        self.pos += 1
        var id_end = self.pos + block_size
        if id_end > len(self.bytes):
            raise Error("UnexpectedEof")
        var id_start = self.pos
        self.pos = id_end
        if (
            self._app_id_is(id_start, block_size, "NETSCAPE2.0")
            or self._app_id_is(id_start, block_size, "ANIMEXTS1.0")
            or self._app_id_is(id_start, block_size, "ANIMEXTS2.0")
        ):
            if self.pos >= len(self.bytes):
                raise Error("UnexpectedEof")
            var sub_len = Int(self.bytes[self.pos])
            self.pos += 1
            if sub_len == 0:
                return
            var sub_end = self.pos + sub_len
            if sub_end > len(self.bytes):
                raise Error("UnexpectedEof")
            if sub_len >= 3 and self.bytes[self.pos] == 1:
                var count = _le16(self.bytes, self.pos + 1)
                if count == 0:
                    self.info.repeat = Repeat.Infinite()
                else:
                    self.info.repeat = Repeat.Finite(count)
            self.pos = sub_end
            self._skip_sub_blocks()
        elif self._app_id_is(id_start, block_size, "ICCRGBG1012"):
            if self.info.icc_profile:
                self._skip_sub_blocks()
                return
            var max_bytes = self.limits.max_bytes
            var profile = List[UInt8]()
            while True:
                if self.pos >= len(self.bytes):
                    raise Error("UnexpectedEof")
                var sub_len = Int(self.bytes[self.pos])
                self.pos += 1
                if sub_len == 0:
                    break
                var sub_end = self.pos + sub_len
                if sub_end > len(self.bytes):
                    raise Error("UnexpectedEof")
                var new_len = len(profile) + sub_len
                if new_len > max_bytes:
                    raise err_memory(new_len, max_bytes)
                for i in range(self.pos, sub_end):
                    profile.append(self.bytes[i])
                self.pos = sub_end
            if len(profile) != 0:
                self.info.icc_profile = Optional[List[UInt8]](profile^)
        else:
            self._skip_sub_blocks()

    def _skip_sub_blocks(mut self) raises:
        while True:
            if self.pos >= len(self.bytes):
                raise Error("UnexpectedEof")
            var n = Int(self.bytes[self.pos])
            self.pos += 1
            if n == 0:
                return
            var end = self.pos + n
            if end > len(self.bytes):
                raise Error("UnexpectedEof")
            self.pos = end


def read_info(bytes: List[UInt8], limits: DecodeLimits) raises -> GifInfo:
    """Parses a GIF header and leading extensions without decoding any frame pixels."""
    var d = GifDecoder(bytes.copy(), limits)
    return d.info.copy()


def decode_first_frame_rgba8(
    bytes: List[UInt8], limits: DecodeLimits
) raises -> Tuple[GifInfo, GifFrame]:
    var d = GifDecoder(bytes.copy(), limits)
    var f = d.next_frame()
    if not f:
        raise Error("MissingData")
    return (d.info.copy(), f.take())
