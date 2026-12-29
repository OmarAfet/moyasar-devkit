# 5. The CLI is written in Rust

Date: 2026-12-30. Status: accepted.

## Context
The relay is Rails, because that is Moyasar's stack. The CLI runs on developers' machines,
which may have no Ruby.

## Decision
Write the CLI in Rust: one static binary, no runtime to install, async I/O with tokio, TLS with
rustls (aws-lc-rs provider, which supports post-quantum key exchange).

## Consequences
- `cargo install --path cli` or a release binary is the whole install.
- The CLI speaks Action Cable's JSON protocol itself (welcome, subscribe, ping, message).
- Two languages in one repo: each is used where it fits; neither is ranked above the other.
