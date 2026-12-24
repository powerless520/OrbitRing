use orbit_core::{direction, flick, Sample, State};
use serde_json::Value;

fn read(name: &str) -> Vec<Value> {
    let path = format!(
        "{}/../../../Shared/Fixtures/{name}.json",
        env!("CARGO_MANIFEST_DIR")
    );
    let cases: Vec<Value> = serde_json::from_slice(&std::fs::read(path).unwrap()).unwrap();
    assert!(!cases.is_empty());
    cases
}

fn index(v: &Value) -> i32 {
    v.as_i64().unwrap_or(-1) as i32
}

#[test]
fn geometry() {
    for d in read("geometry") {
        let result = direction(
            d["dx"].as_f64().unwrap(),
            d["dy"].as_f64().unwrap(),
            index(&d["count"]),
            index(&d["previous"]),
        );
        assert_eq!(result, Some(index(&d["expected"])), "{d}");
    }
}

#[test]
fn flicks_with_platform_margins() {
    for f in read("flicks") {
        let x = f["startX"].as_f64().unwrap_or(600.);
        let dx = f["dx"].as_f64().unwrap();
        let dy = f["dy"].as_f64().unwrap();
        let group = f["hasGroup"] == true;
        let valid = flick(f["ms"].as_f64().unwrap(), dx, dy, 330.)
            && (0.0..1200.).contains(&(x + dx))
            && (-500.0..500.).contains(&dy);
        let room = x.min(1200. - x).min(500.);
        let win = f["expected"].as_bool().unwrap();
        let mac = f["macExpected"].as_bool().unwrap_or(win);
        assert_eq!(
            valid && room >= if group { 271.6 } else { 179.2 },
            win,
            "{f}"
        );
        assert_eq!(
            valid && room >= if group { 276.7 } else { 181. },
            mac,
            "{f}"
        );
    }
}

#[test]
fn gestures_and_navigation() {
    for t in read("gestures")
        .into_iter()
        .chain(read("navigation"))
        .chain(read("turns"))
    {
        let mut layout = [1, 1, 1, 1, 0, 0, 0, 0];
        if let Some(group) = t["group"].as_u64() {
            layout[group as usize] = 4;
        }
        let mut state = State::default();
        let steps = t["steps"].as_array().unwrap();
        assert!(!steps.is_empty());
        for s in steps {
            let dx = s["dx"].as_f64().unwrap();
            let dy = s["dy"].as_f64().unwrap();
            let input = Sample {
                ms: s["ms"].as_f64().unwrap(),
                dx,
                dy,
                travel: dx.hypot(dy),
                diameter: 330.,
                bounded: (t["preview"] == true) as u32,
                shifted: 0,
                dwell_ms: t["dwellMs"].as_u64().unwrap_or(250) as u32,
                turn_angle: if t["continuous"] == true { 60 } else { 0 },
                turn_distance: 44.,
            };
            state = state.step(u64::from_le_bytes(layout), input).unwrap();
            assert_eq!(
                (state.root, state.branch, state.leaf),
                (index(&s["root"]), index(&s["branch"]), index(&s["leaf"])),
                "{} {s}",
                t["name"]
            );
        }
    }
}
