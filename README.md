# Rune port to Mojo

Rust-to-Mojo port of Rune (https://github.com/anomalyco/rune, MIT). Upstream Rust is read-only under `upstream/`.

## What it is

Rune is a native, GPU-rendered UI framework written in Rust. It targets macOS, Windows, Linux, iOS, Android and the web. It ships its own renderer, text stack, layout engine and spring-based motion, so apps do not depend on a platform UI toolkit.

Apps are written as a view function over state: the function returns a tree of elements with layout, styling, focus, roles and press handlers. Every app can also run headless, so an agent can render a frame to PNG, dump the element tree and drive the UI with scripted input.

This repository is a port of Rune's Rust code to Mojo, kept in step with the original by golden-output comparisons.

## Plan

The port plan is in the wiki, not in this repository:

https://github.com/mojo-ports/mojo-rune/wiki/Home

Start on the Home page, then open the page for the step you are working on (for example `Step-047`). Each step page holds that step's full text, including its parts and their done-checks.
