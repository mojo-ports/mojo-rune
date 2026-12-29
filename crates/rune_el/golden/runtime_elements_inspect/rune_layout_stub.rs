// Stand-in for the Taffy enums that upstream runtime/elements/inspect.rs imports from
// `rune_layout::prelude`. Variant order matches the Mojo port (rune_layout/types.mojo).
// Built as an rlib by run.sh; not part of the port.
#![allow(dead_code)]

pub mod prelude {
    #[derive(Clone, Copy, Debug, PartialEq, Eq)]
    pub enum FlexDirection { Row, Column, RowReverse, ColumnReverse }

    #[derive(Clone, Copy, Debug, PartialEq, Eq)]
    pub enum FlexWrap { NoWrap, Wrap, WrapReverse }

    #[derive(Clone, Copy, Debug, PartialEq, Eq)]
    pub enum AlignItemsKeyword {
        Normal, Start, End, FlexStart, FlexEnd, SelfStart, SelfEnd, Center, Baseline, Stretch,
    }

    #[derive(Clone, Copy, Debug, PartialEq, Eq)]
    pub enum AlignContentKeyword {
        Normal, Start, End, FlexStart, FlexEnd, Center, Stretch, SpaceBetween, SpaceEvenly, SpaceAround,
    }
}
