// Rust printer for golden/shared_curves. Builds the upstream canvas/curves.rs `ellipse` and
// `rounded_rect` against the rune-shim crate (its `rune::shape` types). Only the items these two
// functions reach are stubbed in `canvas::shape`; their match arms compile against the same
// NodeShape variant list as upstream.
// Input lines: "E cx cy rx ry" or "R ox oy w h r", with f32 values as hex bit patterns.
// Output: "O <x> <y>" followed by " M|L x y", " Q cx cy x y", " C c1 c2 p" or " Z" per command.
#![allow(dead_code, unused)]

mod canvas {
    pub(crate) mod shape {
        pub(crate) const GLYPH: f32 = 1.0;
        pub(crate) const STACK: f32 = 0.0;
        pub(crate) const RECT_RADIUS: f32 = 0.0;
        pub(crate) fn rim(_w: f32) -> f32 {
            0.0
        }
        #[derive(Clone, Copy, Debug, PartialEq, Eq)]
        pub(crate) enum NodeShape {
            Rect, Subroutine, DividedRect, LinedRect, WindowPane, TaggedRect, Round, Stadium,
            Fork, Circle, DoubleCircle, SmallCircle, FilledCircle, FramedCircle, CrossedCircle,
            Cylinder, LinedCylinder, HCylinder, Delay, CurvedTrapezoid, BowRect, Diamond, Hexagon,
            Asymmetric, LeanRight, LeanLeft, TrapBottom, TrapTop, Card, Note, NotchedPentagon,
            SlopedRect, StackedRect, Triangle, FlippedTriangle, Bolt, Bang, Cloud, Hourglass,
            BraceLeft, BraceRight, Braces, Document, LinedDocument, Documents, TaggedDocument,
            Flag, Text,
        }
    }

    #[path = "@REPO@/upstream/src/crates/rune-mermaid/src/canvas/curves.rs"]
    pub(crate) mod curves;
}

use canvas::curves::{ellipse, rounded_rect};
use rune::shape::{DiagramPathSpec, PathCommand};

fn hx(v: f32) -> String {
    format!("{:08x}", v.to_bits())
}

fn pt(p: [f32; 2]) -> String {
    format!("{} {}", hx(p[0]), hx(p[1]))
}

fn dump(origin: [f32; 2], spec: &DiagramPathSpec) -> String {
    let mut s = format!("O {}", pt(origin));
    for c in spec.commands() {
        match *c {
            PathCommand::MoveTo(p) => s += &format!(" M {}", pt(p)),
            PathCommand::LineTo(p) => s += &format!(" L {}", pt(p)),
            PathCommand::QuadTo(a, p) => s += &format!(" Q {} {}", pt(a), pt(p)),
            PathCommand::CubicTo(a, b, p) => s += &format!(" C {} {} {}", pt(a), pt(b), pt(p)),
            PathCommand::Close => s += " Z",
        }
    }
    s
}

fn f(s: &str) -> f32 {
    f32::from_bits(u32::from_str_radix(s, 16).unwrap())
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let text = std::fs::read_to_string(&args[1]).unwrap();
    for line in text.lines() {
        let v: Vec<&str> = line.split(' ').collect();
        let out = match v[0] {
            "E" => {
                let (o, s) = ellipse([f(v[1]), f(v[2])], f(v[3]), f(v[4]));
                dump(o, &s)
            }
            "R" => {
                let (o, s) = rounded_rect([f(v[1]), f(v[2])], f(v[3]), f(v[4]), f(v[5]));
                dump(o, &s)
            }
            _ => panic!("bad line"),
        };
        println!("{out}");
    }
}
