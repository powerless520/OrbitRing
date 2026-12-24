use std::f64::consts::{FRAC_1_SQRT_2, PI, TAU};

/// Logical offsets, positive y down. Sector zero points north.
pub fn direction(dx: f64, dy: f64, count: i32, previous: i32) -> Option<i32> {
    if !(3..=8).contains(&count) || !dx.is_finite() || !dy.is_finite() {
        return None;
    }
    let radius = (dx * dx + dy * dy).sqrt();
    if !radius.is_finite() {
        return Some(exact_direction(dx, dy, count, previous, dx.hypot(dy)));
    }
    Some(projected(dx, dy, count, previous, radius))
}

// Adapted from feature/v2.6-rust-core (db06756).
// The previous sector wins only inside the 4-point / 3-degree hysteresis band.
#[inline]
fn projected(dx: f64, dy: f64, count: i32, previous: i32, radius: f64) -> i32 {
    // Fold the wheel at its vertical axis and compare the Y projection with the
    // bisectors cos((2k+1) * pi / count). A 4-point arc projects to at most
    // 4 points on either axis, so only that narrow band needs the exact angle.
    let edges: &[f64] = match count {
        3 => &[0.5],
        4 => &[FRAC_1_SQRT_2, -FRAC_1_SQRT_2],
        5 => &[0.8090169943749475, -0.30901699437494734],
        6 => &[0.8660254037844387, 0., -0.8660254037844387],
        7 => &[0.9009688679024191, 0.22252093395631445, -0.6234898018587335],
        8 => &[
            0.9238795325112867,
            0.38268343236508984,
            -0.38268343236508984,
            -0.9238795325112867,
        ],
        _ => return -1,
    };
    // Odd-sized wheels have a bisector pointing straight down.
    if count % 2 == 1 && dy > 0. && dx.abs() <= 4. {
        return exact_direction(dx, dy, count, previous, radius);
    }
    let mut sector = 0;
    for &edge in edges {
        let separation = dy + edge * radius;
        if separation.abs() <= 4. {
            return exact_direction(dx, dy, count, previous, radius);
        }
        if separation < 0. {
            break;
        }
        sector += 1;
    }
    if dx < 0. && sector > 0 {
        count - sector
    } else {
        sector
    }
}

fn exact_direction(dx: f64, dy: f64, count: i32, previous: i32, radius: f64) -> i32 {
    let turns = (dy.atan2(dx) + PI / 2.0) / TAU;
    let next = ((turns * count as f64 + 0.5).floor() as i32).rem_euclid(count);
    if !(0..count).contains(&previous) || previous == next {
        return next;
    }
    let delta = (turns - turns.floor() - previous as f64 / count as f64).abs();
    let buffer = (PI / 60.0).min(4.0 / radius);
    if delta.min(1.0 - delta) * TAU < PI / count as f64 + buffer {
        previous
    } else {
        next
    }
}

/// The caller supplies the platform's usable short side and extra edge margin.
pub fn fit(size: f64, factor: f64, usable: f64, clearance: f64, padding: f64) -> Option<f64> {
    if ![size, factor, usable, clearance, padding]
        .iter()
        .all(|x| x.is_finite())
        || size <= 0.0
        || factor < 1.0
        || padding < 0.0
    {
        return None;
    }
    let normal = size.min((usable / factor).max(1.0));
    let margin = normal * factor / 2.0 + padding;
    let blend = (1.0 - clearance / margin).clamp(0.0, 1.0);
    Some(normal.min((normal * (1.0 - 0.18 * blend)).max(240.0)))
}

/// The platform checks foreground ownership and display boundaries first.
pub fn flick(ms: f64, dx: f64, dy: f64, diameter: f64) -> bool {
    (55.0..=280.0).contains(&ms)
        && dx.is_finite()
        && dy.is_finite()
        && diameter.is_finite()
        && diameter > 0.0
        && dx.hypot(dy) >= (diameter * 0.28).max(80.0)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn axes_and_wrap() {
        for count in 3..=8 {
            for i in 0..count {
                let a = TAU * i as f64 / count as f64;
                assert_eq!(direction(a.sin(), -a.cos(), count, -1), Some(i));
            }
        }
        assert_eq!(direction(f64::NAN, 0., 4, -1), None);
        assert_eq!(direction(1., 1., 9, -1), None);
    }

    #[test]
    fn projection_matches_original_angles() {
        for count in 3..=8 {
            for step in 0..3600 {
                let (sin, cos) = (TAU * step as f64 / 3600.).sin_cos();
                for radius in [45., 60., 120., 240., 3600.] {
                    let (x, y) = (cos * radius, sin * radius);
                    for previous in -1..count {
                        assert_eq!(
                            direction(x, y, count, previous),
                            Some(exact_direction(x, y, count, previous, x.hypot(y)))
                        );
                    }
                }
            }
        }
    }

    #[test]
    fn layout_limits() {
        assert_eq!(fit(330., 1.64, 710., 300., 0.), Some(330.));
        assert!((fit(330., 1.64, 710., 0., 0.).unwrap() - 270.6).abs() < 1e-9);
        assert!(fit(440., 1.58, 280., 0., 16.).unwrap() * 1.58 <= 280.);
        assert_eq!(fit(330., 0., 900., 0., 0.), None);
        assert!(!flick(100., f64::INFINITY, 0., 330.));
    }
}
