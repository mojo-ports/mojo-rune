// Reference for crates/rune_el/el/visuals/screen_scale.mojo: the ScreenUnitOverride::resolve table.
// Logic copied from upstream/src/crates/rune-el/src/el/visuals/screen_scale.rs (ScreenScale, ScreenUnitOverride).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct ScreenScale {
    pub non_scaling_strokes: bool,
    pub screen_text: bool,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct ScreenUnitOverride(u8);

impl ScreenUnitOverride {
    const MASK: u8 = 0b11;
    const OFF: u8 = 1;
    const ON: u8 = 2;
    const STROKES_SHIFT: u8 = 0;
    const TEXT_SHIFT: u8 = 2;

    pub fn resolve(self, inherited: ScreenScale) -> ScreenScale {
        if self.0 == 0 {
            return inherited;
        }
        ScreenScale {
            non_scaling_strokes: match (self.0 >> Self::STROKES_SHIFT) & Self::MASK {
                Self::OFF => false,
                Self::ON => true,
                _ => inherited.non_scaling_strokes,
            },
            screen_text: match (self.0 >> Self::TEXT_SHIFT) & Self::MASK {
                Self::OFF => false,
                Self::ON => true,
                _ => inherited.screen_text,
            },
        }
    }
}

fn main() {
    let inherits = [
        ScreenScale { non_scaling_strokes: false, screen_text: false },
        ScreenScale { non_scaling_strokes: true, screen_text: false },
        ScreenScale { non_scaling_strokes: false, screen_text: true },
        ScreenScale { non_scaling_strokes: true, screen_text: true },
    ];
    for b in 0u8..16 {
        for inh in inherits {
            let r = ScreenUnitOverride(b).resolve(inh);
            println!(
                "{} {} {} -> {} {}",
                b,
                inh.non_scaling_strokes as u8,
                inh.screen_text as u8,
                r.non_scaling_strokes as u8,
                r.screen_text as u8
            );
        }
    }
}
