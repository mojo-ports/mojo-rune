# Synthetic Devanagari pre-base diagnostic

The fixture maps `क` to gid 1 and pre-base `ि` to gid 2. Its `pref` lookup is
at Indic stage 5 with mask `1 << 13`; its `rlig` lookup maps the base to gid 3
in presentation stage 13. Rust's complex Indic path reorders the matra before
the base and merges both clusters to 0, yielding `2:0 3:0`.

The Rust schedule and output are the oracle. The Mojo expected file records the
same desired result so the golden becomes an equality check when production
Indic routing is complete.
