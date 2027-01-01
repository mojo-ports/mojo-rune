// Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio (verification driver)
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
// Stand-in for crate::flac (only FlacStreamInfo and parse_stream_info, copied verbatim from
// upstream/src/crates/rune-audio/src/flac.rs; the full flac module cannot be included because its
// child modules do not resolve from a path attribute).
#![allow(dead_code)]
use crate::error::AudioError;
const STREAMINFO_LEN: usize = 34;
const MIN_BLOCK_SIZE: u16 = 16;
const MAX_FRAME_HEADER_SAMPLE_RATE: u32 = 655_350;
/// Parsed RFC 9639 `STREAMINFO` metadata block.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct FlacStreamInfo {
    /// Minimum block size in interchannel samples (`16..=65_535`).
    pub min_block_size: u16,
    /// Maximum block size in interchannel samples (`min_block_size..=65_535`).
    pub max_block_size: u16,
    /// Minimum frame size in bytes, or `0` if unknown.
    pub min_frame_size: u32,
    /// Maximum frame size in bytes, or `0` if unknown.
    pub max_frame_size: u32,
    /// Sample rate in hertz (`1..=1_048_575`).
    pub sample_rate: u32,
    /// Number of audio channels (`1..=8`).
    pub channels: u16,
    /// Bits per sample (`4..=32`).
    pub bits_per_sample: u16,
    /// Total interchannel samples in the stream, or `0` if unknown.
    pub total_samples: u64,
    /// Unencoded audio MD5 signature, or all zeros if unset.
    pub md5: [u8; 16],
}

/// Parses a 34-byte `STREAMINFO` metadata block payload.
pub fn parse_stream_info(payload: &[u8]) -> Result<FlacStreamInfo, AudioError> {
    if payload.len() != STREAMINFO_LEN {
        return Err(AudioError::InvalidHeader);
    }
    let min_block_size = u16::from_be_bytes([payload[0], payload[1]]);
    let max_block_size = u16::from_be_bytes([payload[2], payload[3]]);
    if min_block_size < MIN_BLOCK_SIZE || max_block_size < min_block_size {
        return Err(AudioError::InvalidHeader);
    }
    let min_frame_size = u32::from_be_bytes([0, payload[4], payload[5], payload[6]]);
    let max_frame_size = u32::from_be_bytes([0, payload[7], payload[8], payload[9]]);
    let packed = u64::from_be_bytes([
        payload[10],
        payload[11],
        payload[12],
        payload[13],
        payload[14],
        payload[15],
        payload[16],
        payload[17],
    ]);
    let sample_rate = ((packed >> 44) & 0xF_FFFF) as u32;
    let channels = (((packed >> 41) & 0x07) as u16) + 1;
    let bits_per_sample = (((packed >> 36) & 0x1F) as u16) + 1;
    let total_samples = packed & 0x0F_FFFF_FFFF;

    // 20-bit STREAMINFO sample rate spans 1..=1_048_575 Hz (checked against DecodeLimits on decode).
    if sample_rate == 0 {
        return Err(AudioError::InvalidHeader);
    }
    if !(4..=32).contains(&bits_per_sample) {
        return Err(AudioError::InvalidHeader);
    }
    let mut md5 = [0u8; 16];
    md5.copy_from_slice(&payload[18..34]);

    Ok(FlacStreamInfo {
        min_block_size,
        max_block_size,
        min_frame_size,
        max_frame_size,
        sample_rate,
        channels,
        bits_per_sample,
        total_samples,
        md5,
    })
}
