# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-speech/src/linux/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Linux speech-dispatcher SSIP backend. Partial port: only `ssip.mojo` is here.

Deviation (thread rule): Rust `LinuxBackend` runs a reader thread and a writer thread per
connection, with `Arc`, `Mutex`, `mpsc` and `JoinHandle` retirement. Mojo here is single-threaded,
so the connection lifecycle must be modeled synchronously. That part is NOT ported yet: it needs a
socket transport (Unix and TCP, `rune_unix/socket.mojo` is the candidate) and a synchronous
request/reply loop in place of the threads. Until then `LinuxBackend` does not exist in Mojo.

Not ported: `client` (mod.rs 819 lines minus the codec), `try_spawn_speechd`, and the 11
mock-daemon tests (the round trip plus 10 `linux_hardening` tests). The codec (`ssip.mojo`) is complete.
"""
