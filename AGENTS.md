# Agent rules for the Rune port

These rules apply to every agent and person working in this repository. The plan is in the wiki (see README.md).

## A port part never stops on unwinding or threads

Mojo 1.3 has no unwinding and no Send/Sync. Do not mark a part blocked, partial or skipped because an upstream test uses one of these. Use the substitute below and port the test.

| Upstream construct | Port substitute |
|---|---|
| `catch_unwind`, `resume_unwind`, `should_panic`, panic hooks | A function that raises is the panic. Check it with `catch_raise` (rune_thread isolate helpers). Assert the raise happened and that state was rolled back or left unchanged. |
| `std::thread::spawn`, `join`, `Mutex`, `Condvar`, scoped threads | `rune_thread` (pthread spawn and join, Mutex, Condvar). Step 161 is done. |
| `thread_local!` identity, per-thread state | `rune_thread` `ThreadKey`. |
| `Weak` pointers, `Arc::downgrade`, `Arc::strong_count` | An explicit generation or handle value that the owner invalidates. |
| `Send`/`Sync` compile checks | Drop the check. Note it in the test file header. |

Only a construct with no substitute above may stay unported. If you do this, name the construct and the test in the part's status line, with the reason.

## Ownership comes from the wiki

There is no fixed crate skip list. A part is off limits only when the wiki marks it as taken by another writer (for example a Codex mark on its step page). Check the step page before you start a part, and leave alone any part it marks as taken.

## Other rules

- Do not commit or push unless the user asks for it.
- Do not edit files that another session holds. Check `git status` first, and do not revert or stash other people's edits.
- Run every touched test with `mojo run --Werror`.
