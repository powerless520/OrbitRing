use crate::direction;
use std::f64::consts::TAU;

/// One byte per clockwise sector, least significant first. 1 = direct
/// (including pending), 3..8 = number of children, 0 = trailing padding.
fn layout(encoded: u64) -> Option<([u8; 8], i32)> {
    let slots = encoded.to_le_bytes();
    let n = slots.iter().take_while(|&&s| s != 0).count();
    if n < 3
        || slots[..n].iter().any(|s| !matches!(s, 1 | 3..=8))
        || slots[n..].iter().any(|&s| s != 0)
    {
        return None;
    }
    Some((slots, n as i32))
}

#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct Sample {
    pub ms: f64,
    pub dx: f64,
    pub dy: f64,
    pub travel: f64,
    pub diameter: f64,
    pub bounded: u32,
    pub shifted: u32,
    pub dwell_ms: u32,
    /// Zero keeps classic dwell-only selection.
    pub turn_angle: u32,
    pub turn_distance: f64,
}

#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct State {
    pub last_ms: f64,
    pub open_ms: f64,
    pub root: i32,
    pub branch: i32,
    pub leaf: i32,
    pub returned: u32,
    pub anchor_x: f64,
    pub anchor_y: f64,
    pub turned: u64,
}

impl Default for State {
    fn default() -> Self {
        Self {
            last_ms: 0.,
            open_ms: -1.,
            root: -1,
            branch: -1,
            leaf: -1,
            returned: 0,
            anchor_x: 0.,
            anchor_y: 0.,
            turned: 0,
        }
    }
}

impl State {
    // Invalid input poisons this gesture. No stale selection may survive.
    pub const INVALID: Self = Self {
        last_ms: 0.,
        open_ms: -1.,
        root: -2,
        branch: -1,
        leaf: -1,
        returned: 0,
        anchor_x: 0.,
        anchor_y: 0.,
        turned: 0,
    };

    #[inline(always)]
    pub fn step(self, encoded: u64, p: Sample) -> Option<Self> {
        let (slots, count) = layout(encoded)?;
        if ![
            p.ms,
            p.dx,
            p.dy,
            p.travel,
            p.diameter,
            self.last_ms,
            self.open_ms,
            self.anchor_x,
            self.anchor_y,
            p.turn_distance,
        ]
        .iter()
        .all(|v| v.is_finite())
            || p.ms < self.last_ms
            || self.last_ms < 0.
            || p.travel < 0.
            || p.diameter <= 0.
            || p.bounded > 1
            || p.shifted > 1
            || !(100..=600).contains(&p.dwell_ms)
            || (p.turn_angle != 0
                && (!(35..=90).contains(&p.turn_angle)
                    || !(24.0..=80.0).contains(&p.turn_distance)))
            || self.turned > 1
            || self.returned > 1
            || !(-1..count).contains(&self.root)
        {
            return None;
        }
        let children = if self.root < 0 {
            0
        } else {
            slots[self.root as usize] as i32
        };
        let expanded = self.branch >= 0;
        if (self.turned == 1 && (!expanded || p.turn_angle == 0 || p.shifted == 1))
            || (self.branch != -1 && (self.branch != self.root || children < 3))
            || (self.leaf != -1 && (!expanded || !(0..children).contains(&self.leaf)))
            || (self.open_ms != -1. && (expanded || children < 3 || self.open_ms < self.last_ms))
        {
            return None;
        }

        let distance = p.dx.hypot(p.dy);
        let hub = p.diameter * 0.17;
        let returned = self.returned == 1 || (distance <= hub && self.root >= 0);
        let clear = Self {
            last_ms: p.ms,
            returned: returned as u32,
            ..Self::default()
        };
        let limit = if expanded { 0.79 } else { 0.5 };
        if p.travel < (if p.shifted == 1 { 28. } else { 10. })
            || distance <= hub + if returned { 4. } else { 0. }
            || (self.turned == 1 && distance > p.diameter * 0.79)
        {
            return Some(clear);
        }

        let mut next = Self {
            last_ms: p.ms,
            returned: 0,
            leaf: -1,
            ..self
        };
        // Measure the second stroke from a fixed corner. In particular, a string
        // of small moves must count just as much as a single coalesced event.
        let continuous = p.turn_angle != 0 && p.shifted == 0;
        let pending = self.open_ms > p.ms && continuous;
        let anchor = self.anchor_x.hypot(self.anchor_y);
        if self.turned == 1 || (pending && anchor >= p.diameter * 0.24) {
            let x = p.dx - self.anchor_x;
            let y = p.dy - self.anchor_y;
            let length = x.hypot(y);
            let dot = x * self.anchor_x + y * self.anchor_y;
            let scale = length * anchor;
            // Rotating a point onto a non-cardinal axis can lose a few ulps
            // exactly on the configured angular or distance boundary.
            let lateral = dot <= scale * ((p.turn_angle as f64).to_radians().cos() + 1e-12)
                && dot > -scale * std::f64::consts::FRAC_1_SQRT_2;
            if self.turned == 1 || lateral {
                if distance > p.diameter * 0.79 {
                    return Some(clear);
                }
                // A short lateral segment can cross a narrow sector boundary
                // before reaching the activation distance. Keep the parent pending.
                if self.turned == 0 && length + 1e-9 < p.turn_distance {
                    return Some(next);
                }
                next.turned = 1;
                next.branch = self.root;
                next.open_ms = -1.;
                if length >= p.turn_distance * 0.55 {
                    let (sin, cos) = (TAU * self.root as f64 / count as f64).sin_cos();
                    next.leaf =
                        direction(x * cos + y * sin, y * cos - x * sin, children, self.leaf)?;
                }
                return Some(next);
            }
        }
        if (p.bounded == 1 || p.shifted == 1) && distance > p.diameter * limit {
            return Some(clear);
        }
        if expanded && distance >= p.diameter * 0.49 {
            if distance >= p.diameter * 0.51 {
                let (sin, cos) = (TAU * self.branch as f64 / count as f64).sin_cos();
                next.leaf = direction(
                    p.dx * cos + p.dy * sin,
                    p.dy * cos - p.dx * sin,
                    children,
                    self.leaf,
                )?;
            }
            return Some(next);
        }
        let root = direction(p.dx, p.dy, count, self.root)?;
        let group = slots[root as usize] > 1;
        if group && distance > p.diameter / 2. {
            return Some(Self {
                returned: 0,
                ..clear
            });
        }
        if root != self.root {
            next.root = root;
            next.branch = -1;
            next.anchor_x = 0.;
            next.anchor_y = 0.;
            next.open_ms = if group { p.ms + p.dwell_ms as f64 } else { -1. };
        } else if self.open_ms >= 0. && p.ms >= self.open_ms {
            next.branch = root;
            next.open_ms = -1.;
        }
        if continuous && next.open_ms >= 0. {
            // Advance on outward strokes only. Transverse jitter must neither
            // reset the corner each frame nor accumulate as travelled distance.
            let x = p.dx - next.anchor_x;
            let y = p.dy - next.anchor_y;
            if root != self.root
                || anchor < p.diameter * 0.24
                || x * next.anchor_x + y * next.anchor_y
                    > x.hypot(y) * anchor * (p.turn_angle as f64).to_radians().cos()
            {
                next.anchor_x = p.dx;
                next.anchor_y = p.dy;
            }
        }
        Some(next)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    const UP: Sample = Sample {
        ms: 100.,
        dx: 0.,
        dy: -100.,
        travel: 100.,
        diameter: 330.,
        bounded: 0,
        shifted: 0,
        dwell_ms: 250,
        turn_angle: 0,
        turn_distance: 44.,
    };

    #[test]
    fn turn_is_independent_of_event_density() {
        for sectors in 3..=8 {
            for parent in 0..sectors {
                let mut slots = [0u8; 8];
                slots[..sectors].fill(1);
                slots[parent] = 4;
                let layout = u64::from_le_bytes(slots);
                let (sin, cos) = (TAU * parent as f64 / sectors as f64).sin_cos();
                for r in [85., 160.] {
                    for step in [1, 5, 60] {
                        let mut state = State::default();
                        for i in (0..=60).step_by(step) {
                            let lateral = i as f64;
                            let p = Sample {
                                ms: lateral,
                                dx: r * sin + lateral * cos,
                                dy: -r * cos + lateral * sin,
                                travel: r.hypot(lateral),
                                turn_angle: 60,
                                bounded: 1,
                                ..UP
                            };
                            state = state.step(layout, p).unwrap();
                            assert_eq!(state.root, parent as i32);
                            assert_eq!(
                                state.leaf,
                                if i >= 44 { 1 } else { -1 },
                                "{sectors}/{parent} r={r} i={i} step={step} {state:?}"
                            );
                        }
                    }
                }
            }
        }
    }

    #[test]
    fn rejects_short_radial_reverse_and_shifted_turns() {
        let layout = 0x01010104;
        let start = Sample {
            turn_angle: 60,
            ..UP
        };
        let parent = State::default().step(layout, start).unwrap();
        for (dx, dy) in [
            (0., -150.),
            (10., -150.),
            (30., -95.),
            (0., 80.),
            (4., -65.),
        ] {
            let p = Sample { dx, dy, ..start };
            assert_eq!(parent.step(layout, p).unwrap().turned, 0);
        }
        let turn = Sample { dx: 50., ..start };
        for p in [
            Sample { shifted: 1, ..turn },
            Sample {
                turn_angle: 0,
                ..turn
            },
            Sample {
                turn_distance: 51.,
                ..turn
            },
            Sample { travel: 0., ..turn },
            Sample { ms: 350., ..turn },
        ] {
            assert_eq!(parent.step(layout, p).unwrap().turned, 0);
        }
        let diagonal = Sample {
            dx: 45.,
            dy: -130.,
            ..start
        };
        assert_eq!(parent.step(layout, diagonal).unwrap().turned, 0);
        assert_eq!(
            parent
                .step(
                    layout,
                    Sample {
                        turn_angle: 45,
                        ..diagonal
                    }
                )
                .unwrap()
                .turned,
            1
        );
        for invalid in [
            Sample {
                turn_angle: 99,
                ..turn
            },
            Sample {
                dwell_ms: 0,
                ..turn
            },
            Sample {
                turn_distance: f64::NAN,
                ..turn
            },
        ] {
            assert!(parent.step(layout, invalid).is_none());
        }
    }

    #[test]
    fn rejects_invalid_state_and_time() {
        let s = State::default().step(0x010104, UP).unwrap();
        assert_eq!(s.open_ms, 350.);
        assert!(s.step(0x010104, Sample { ms: 99., ..UP }).is_none());
        assert!(s.step(0x010104, Sample { ms: f64::NAN, ..UP }).is_none());
        assert!(State::INVALID.step(0x010104, UP).is_none());
        assert!(State { branch: 7, ..s }.step(0x010104, UP).is_none());
        for layout in [0, 0x0101, 0x01000101, 0x010102, 0x010109] {
            assert!(State::default().step(layout, UP).is_none());
        }
    }

    #[test]
    fn shifted_and_screen_guards() {
        for (travel, root) in [(0., -1), (27., -1), (28., 0)] {
            let p = Sample {
                travel,
                shifted: 1,
                ..UP
            };
            assert_eq!(State::default().step(0x010101, p).unwrap().root, root);
        }
    }
}
