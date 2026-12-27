# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-sha/src/hmac.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RFC 2104 HMAC (SHA-256 and SHA-512) and RFC 5869 HKDF extract/expand."""

from rune_sha.sha_ct import constant_time_eq, wipe_bytes
from rune_sha.sha_sha256 import Sha256, sha256
from rune_sha.sha_sha512 import Sha512, sha512

comptime IPAD: UInt8 = 0x36
comptime OPAD: UInt8 = 0x5C
comptime HKDF_SHA256_MAX_LEN = 255 * Sha256.DIGEST_LEN
comptime HKDF_SHA512_MAX_LEN = 255 * Sha512.DIGEST_LEN


@fieldwise_init
struct HkdfInvalidLength(Copyable, Equatable, Writable):
    def write_to(self, mut writer: Some[Writer]):
        writer.write("HKDF PRK shorter than hash length or output exceeds 255 * hash length")

    def __eq__(self, other: Self) -> Bool:
        return True

struct HmacSha256(Copyable, Writable):
    var inner: Sha256
    var outer: Sha256

    comptime BLOCK_LEN = Sha256.BLOCK_LEN
    comptime DIGEST_LEN = Sha256.DIGEST_LEN

    def __init__(out self, key: Span[mut=False, UInt8, _]):
        var key_block = List[UInt8](length=Sha256.BLOCK_LEN, fill=0)
        if len(key) > Sha256.BLOCK_LEN:
            var hashed = sha256(key)
            for i in range(Sha256.DIGEST_LEN):
                key_block[i] = hashed[i]
            wipe_bytes(hashed)
        else:
            for i in range(len(key)):
                key_block[i] = key[i]
        var pad = List[UInt8](length=Sha256.BLOCK_LEN, fill=0)
        for i in range(Sha256.BLOCK_LEN):
            pad[i] = key_block[i] ^ IPAD
        self.inner = Sha256()
        self.inner.update(pad)
        for i in range(Sha256.BLOCK_LEN):
            pad[i] = key_block[i] ^ OPAD
        self.outer = Sha256()
        self.outer.update(pad)
        wipe_bytes(key_block)
        wipe_bytes(pad)

    def update(mut self, data: Span[mut=False, UInt8, _]):
        self.inner.update(data)

    def chain_update(var self, data: Span[mut=False, UInt8, _]) -> Self:
        self.inner.update(data)
        return self^

    def finalize(var self) -> List[UInt8]:
        var inner_digest = self.inner.finalize_reset()
        self.outer.update(inner_digest)
        wipe_bytes(inner_digest)
        return self.outer.finalize_reset()

    def verify(var self, expected: Span[mut=False, UInt8, _]) -> Bool:
        """Constant-time compare; false when expected has the wrong length."""
        var tag = self^.finalize()
        var ok = constant_time_eq(tag, expected)
        wipe_bytes(tag)
        return ok

    @staticmethod
    def mac(key: Span[mut=False, UInt8, _], data: Span[mut=False, UInt8, _]) -> List[UInt8]:
        return hmac_sha256(key, data)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("HmacSha256 { .. }")

    def write_repr_to(self, mut writer: Some[Writer]):
        writer.write("HmacSha256 { .. }")


def hmac_sha256(key: Span[mut=False, UInt8, _], data: Span[mut=False, UInt8, _]) -> List[UInt8]:
    var mac = HmacSha256(key)
    mac.update(data)
    return mac^.finalize()


def hkdf_extract(salt: Span[mut=False, UInt8, _], ikm: Span[mut=False, UInt8, _]) -> List[UInt8]:
    """Empty salt is treated as DIGEST_LEN zero bytes (RFC 5869 Section 2.2)."""
    if len(salt) == 0:
        var zeros = List[UInt8](length=Sha256.DIGEST_LEN, fill=0)
        return hmac_sha256(zeros, ikm)
    return hmac_sha256(salt, ikm)


def hkdf_expand(prk: Span[mut=False, UInt8, _], info: Span[mut=False, UInt8, _], mut okm: List[UInt8]) raises HkdfInvalidLength:
    """Fills okm; raises HkdfInvalidLength when prk < HashLen or okm > 255 * HashLen."""
    if len(prk) < Sha256.DIGEST_LEN or len(okm) > HKDF_SHA256_MAX_LEN:
        raise HkdfInvalidLength()
    if len(okm) == 0:
        return
    var base = HmacSha256(prk)
    var prev = List[UInt8](length=Sha256.DIGEST_LEN, fill=0)
    var has_prev = False
    var idx = 0
    var pos = 0
    while pos < len(okm):
        var counter = UInt8(idx + 1)
        var mac = base.copy()
        if has_prev:
            mac.update(prev)
        mac.update(info)
        var cb = List[UInt8](length=1, fill=counter)
        mac.update(cb)
        prev = mac^.finalize()
        has_prev = True
        var take = min(Sha256.DIGEST_LEN, len(okm) - pos)
        for i in range(take):
            okm[pos + i] = prev[i]
        pos += take
        idx += 1
    wipe_bytes(prev)

struct HmacSha512(Copyable, Writable):
    var inner: Sha512
    var outer: Sha512

    comptime BLOCK_LEN = Sha512.BLOCK_LEN
    comptime DIGEST_LEN = Sha512.DIGEST_LEN

    def __init__(out self, key: Span[mut=False, UInt8, _]):
        var key_block = List[UInt8](length=Sha512.BLOCK_LEN, fill=0)
        if len(key) > Sha512.BLOCK_LEN:
            var hashed = sha512(key)
            for i in range(Sha512.DIGEST_LEN):
                key_block[i] = hashed[i]
            wipe_bytes(hashed)
        else:
            for i in range(len(key)):
                key_block[i] = key[i]
        var pad = List[UInt8](length=Sha512.BLOCK_LEN, fill=0)
        for i in range(Sha512.BLOCK_LEN):
            pad[i] = key_block[i] ^ IPAD
        self.inner = Sha512()
        self.inner.update(pad)
        for i in range(Sha512.BLOCK_LEN):
            pad[i] = key_block[i] ^ OPAD
        self.outer = Sha512()
        self.outer.update(pad)
        wipe_bytes(key_block)
        wipe_bytes(pad)

    def update(mut self, data: Span[mut=False, UInt8, _]):
        self.inner.update(data)

    def chain_update(var self, data: Span[mut=False, UInt8, _]) -> Self:
        self.inner.update(data)
        return self^

    def finalize(var self) -> List[UInt8]:
        var inner_digest = self.inner.finalize_reset()
        self.outer.update(inner_digest)
        wipe_bytes(inner_digest)
        return self.outer.finalize_reset()

    def verify(var self, expected: Span[mut=False, UInt8, _]) -> Bool:
        """Constant-time compare; false when expected has the wrong length."""
        var tag = self^.finalize()
        var ok = constant_time_eq(tag, expected)
        wipe_bytes(tag)
        return ok

    @staticmethod
    def mac(key: Span[mut=False, UInt8, _], data: Span[mut=False, UInt8, _]) -> List[UInt8]:
        return hmac_sha512(key, data)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("HmacSha512 { .. }")

    def write_repr_to(self, mut writer: Some[Writer]):
        writer.write("HmacSha512 { .. }")


def hmac_sha512(key: Span[mut=False, UInt8, _], data: Span[mut=False, UInt8, _]) -> List[UInt8]:
    var mac = HmacSha512(key)
    mac.update(data)
    return mac^.finalize()


def hkdf_extract_sha512(salt: Span[mut=False, UInt8, _], ikm: Span[mut=False, UInt8, _]) -> List[UInt8]:
    """Empty salt is treated as DIGEST_LEN zero bytes (RFC 5869 Section 2.2)."""
    if len(salt) == 0:
        var zeros = List[UInt8](length=Sha512.DIGEST_LEN, fill=0)
        return hmac_sha512(zeros, ikm)
    return hmac_sha512(salt, ikm)


def hkdf_expand_sha512(prk: Span[mut=False, UInt8, _], info: Span[mut=False, UInt8, _], mut okm: List[UInt8]) raises HkdfInvalidLength:
    """Fills okm; raises HkdfInvalidLength when prk < HashLen or okm > 255 * HashLen."""
    if len(prk) < Sha512.DIGEST_LEN or len(okm) > HKDF_SHA512_MAX_LEN:
        raise HkdfInvalidLength()
    if len(okm) == 0:
        return
    var base = HmacSha512(prk)
    var prev = List[UInt8](length=Sha512.DIGEST_LEN, fill=0)
    var has_prev = False
    var idx = 0
    var pos = 0
    while pos < len(okm):
        var counter = UInt8(idx + 1)
        var mac = base.copy()
        if has_prev:
            mac.update(prev)
        mac.update(info)
        var cb = List[UInt8](length=1, fill=counter)
        mac.update(cb)
        prev = mac^.finalize()
        has_prev = True
        var take = min(Sha512.DIGEST_LEN, len(okm) - pos)
        for i in range(take):
            okm[pos + i] = prev[i]
        pos += take
        idx += 1
    wipe_bytes(prev)
