use orbit_core::{
    plugin::{self, Error},
    Workflow,
};
use serde_json::{json, Value};

const DESK: &[u8] = include_bytes!("../../../../Shared/Plugins/Desk.plugin.json");
const DEV: &[u8] = include_bytes!("../../../../Shared/Plugins/Developer.plugin.json");

fn parse(bytes: &[u8]) -> Value {
    serde_json::from_slice(bytes).unwrap()
}
fn encode(value: &Value) -> Result<Vec<u8>, Error> {
    plugin::encode(value.to_string().as_bytes())
}
fn plan(value: &Value, command: &str) -> Result<Vec<u8>, Error> {
    plugin::plan(
        json!({"manifest":value,"command":command})
            .to_string()
            .as_bytes(),
    )
}

#[test]
fn shared_steps_and_plans() {
    let cases = parse(include_bytes!("../../../../Shared/Fixtures/plugins.json"));
    for case in cases.as_array().unwrap() {
        let mut file = parse(DESK);
        file["commands"][0]["steps"] = case["steps"].clone();
        let result = plugin::read(file.to_string().as_bytes());
        assert_eq!(result.is_ok(), case["valid"], "{}", case["name"]);
        if let Ok(bytes) = result {
            assert_eq!(parse(&bytes), file);
            assert_eq!(parse(&plan(&file, "downloads").unwrap()), case["steps"]);
        } else {
            // Never plan a different command in a partially invalid plugin.
            assert_eq!(plan(&file, "documents"), result);
        }
    }
}

#[test]
fn portable_files_and_file_limit() {
    let desk = plugin::read(DESK).unwrap();
    assert_eq!(
        plugin::read(include_bytes!("../../../../Shared/FromWindows.plugin.json")).unwrap(),
        desk
    );
    assert_eq!(plugin::encode(&desk).unwrap(), desk);
    let mut file = [b"\xef\xbb\xbf".as_slice(), DESK].concat();
    file.resize(plugin::LIMIT, b' ');
    assert_eq!(plugin::read(&file).unwrap(), desk);
    file.push(b' ');
    assert_eq!(plugin::read(&file), Err(Error::Size));
    assert_eq!(plugin::read(&[]), Err(Error::Size));
    assert_eq!(plugin::read(b"\xff"), Err(Error::Malformed));
    let dev = parse(DEV);
    assert_eq!(plan(&dev, "missing"), Err(Error::Unavailable));
    assert_eq!(
        parse(&plan(&dev, "work").unwrap()),
        dev["commands"][0]["steps"]
    );
}

#[test]
fn strict_fields_and_types() {
    for (pointer, field) in [
        ("", "enabled"),
        ("", "bindings"),
        ("/commands/0", "path"),
        ("/commands/0/steps/0", "args"),
    ] {
        let mut file = parse(DEV);
        file.pointer_mut(pointer).unwrap()[field] = json!(true);
        assert_eq!(encode(&file), Err(Error::Malformed));
    }
    let mut file = parse(DEV);
    file["commands"][0]["steps"][1]["value"] = json!(500);
    assert_eq!(encode(&file), Err(Error::Malformed));
    let duplicate = String::from_utf8(DESK.to_vec())
        .unwrap()
        .replacen('{', r#"{"version":1,"#, 1);
    assert_eq!(plugin::read(duplicate.as_bytes()), Err(Error::Malformed));
    let request = json!({"manifest":parse(DEV),"command":"work","bindings":{}});
    assert_eq!(
        plugin::plan(request.to_string().as_bytes()),
        Err(Error::Malformed)
    );
}

#[test]
fn metadata_command_and_size_limits() {
    for (field, value) in [
        ("id", json!("one")),
        ("id", json!("a..b")),
        ("id", json!("Bad.name")),
        ("name", json!("\u{202e}")),
        ("name", json!(" ")),
        ("revision", json!(0)),
        ("revision", json!(1000000)),
        ("version", json!(2)),
    ] {
        let mut file = parse(DESK);
        file[field] = value;
        assert_eq!(encode(&file), Err(Error::Metadata));
    }
    let mut file = parse(DEV);
    file["name"] = json!("🌍".repeat(24));
    encode(&file).unwrap();
    file["name"] = json!("🌍".repeat(25));
    assert_eq!(encode(&file), Err(Error::Metadata));
    let mut file = parse(DEV);
    file["commands"][0]["id"] = json!("project");
    assert_eq!(encode(&file), Err(Error::Command));
    let mut file = parse(DEV);
    let url = "https://example.org/";
    let step = json!({"kind":"website","value":format!("{}{}",url,"a".repeat(2048-url.len()))});
    file["commands"][1]["steps"][0] = step.clone();
    encode(&file).unwrap();
    file["commands"][1]["steps"][0]["value"] =
        json!(format!("{}x", step["value"].as_str().unwrap()));
    assert_eq!(encode(&file), Err(Error::Step));
    let commands = |n| {
        (0..n)
            .map(|i| json!({"id":format!("a{i}"),"name":"A","steps":[step]}))
            .collect::<Vec<_>>()
    };
    file["commands"] = json!(commands(13));
    assert_eq!(encode(&file), Err(Error::Command));
    file["commands"] = json!(commands(12));
    encode(&file).unwrap();
    for cmd in file["commands"].as_array_mut().unwrap() {
        cmd["steps"] = json!(vec![&step; 8]);
    }
    assert_eq!(encode(&file), Err(Error::Size));
}

fn start(count: u32) -> Workflow {
    Workflow {
        count,
        ..Default::default()
    }
}

#[test]
fn ordered_workflow_and_terminal_states() {
    let open = start(3).advance(0, 0, 0);
    assert_eq!(open.phase, 1);
    let second = open.advance(1, 0, 0);
    assert_eq!((second.index, second.phase), (1, 0));
    let waiting = second.advance(0, 1, 3000);
    assert_eq!((waiting.phase, waiting.waited_ms), (2, 3000));
    let last = waiting.advance(1, 1, 0).advance(0, 2, 0);
    let complete = last.advance(1, 2, 0);
    assert_eq!((complete.index, complete.phase), (3, 3));
    let failed = waiting.advance(2, 1, 0);
    assert_eq!((failed.index, failed.phase), (1, 4));
    for state in [start(3), open, waiting, last] {
        let cancelled = state.advance(3, state.index, 0);
        assert_eq!((cancelled.phase, cancelled.index), (5, state.index));
        assert_eq!(cancelled.advance(1, state.index, 0), cancelled);
    }
    assert_eq!(failed.advance(1, 1, 0), failed);
    assert_eq!(complete.advance(3, 2, 0), complete);
    assert_eq!(start(1).advance(0, 0, 1).advance(1, 0, 0).phase, 3);
}

#[test]
fn invalid_transitions_stop_before_dispatch() {
    let next = start(3).advance(0, 0, 30000).advance(1, 0, 0);
    let full = Workflow {
        waited_ms: 120_000,
        ..next
    };
    assert_eq!(next.advance(0, 1, 30000).waited_ms, 60000);
    assert_eq!(start(32).advance(0, 0, 0).phase, 1);
    for state in [
        Workflow {
            phase: 99,
            ..start(1)
        }
        .advance(3, 0, 0),
        start(0).advance(0, 0, 0),
        start(33).advance(0, 0, 0),
        start(2).advance(1, 0, 0),
        start(2).advance(0, 0, 30001),
        full.advance(0, 1, 1),
        next.advance(1, 0, 0),
        next.advance(0, 1, 0).advance(0, 1, 0),
        next.advance(0, 1, 0).advance(1, 1, 1),
        next.advance(0, 1, 0).advance(1, 1, 0).advance(0, 2, 1),
        next.advance(99, 1, 0),
    ] {
        assert_eq!(state.phase, 6);
        assert_eq!(state.advance(0, state.index, 0), state);
    }
}
