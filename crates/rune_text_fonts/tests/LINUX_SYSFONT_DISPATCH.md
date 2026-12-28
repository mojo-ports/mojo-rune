# Linux system-font dispatch gate

Run `crates/rune_text_fonts/tests/run_linux_sysfont_dispatch.sh` from a Linux
checkout with Pixi/Mojo, a C compiler, and Fontconfig installed. The script
builds the four POSIX/Fontconfig bridge sources into a temporary shared library,
then compiles and runs `test_sysfont_linux_dispatch.mojo` with `--Werror`.

The focused test discovers a real Fontconfig family, routes that family through
`FontState.load_installed`, and checks that the family and font file were
registered in the collection. It also checks the script-fallback path for Latin
text through Fontconfig, file loading, and collection registration.

This gate has not been executed on Linux in this work session; a passing run on
a Linux host is still required to close step 40. The macOS CoreText tests do
not establish Fontconfig runtime behavior. The test also does not cover Linux
generic slot fallback selection or asynchronous worker behavior.
