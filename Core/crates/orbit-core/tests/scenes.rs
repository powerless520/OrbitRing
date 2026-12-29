use orbit_core::scene::{self, Error, LIMIT};
use serde_json::{json, Value};
use std::fs;
use std::path::Path;

const CASES: &[u8] = include_bytes!("../../../../Shared/Fixtures/scenes.json");

fn recipe() -> Value {
    json!({"format":"OrbitRingScene","version":1,"name":"工作",
        "steps":[{"kind":"browser","value":""}],"text":""})
}

#[test]
fn scene_examples_are_stable_and_portable() {
    let folder = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../../Windows/Examples/Scenes");
    let mut count = 0;
    for file in fs::read_dir(folder).unwrap() {
        let path = file.unwrap().path();
        if !path.extension().is_some_and(|ext| ext == "json") {
            continue;
        }
        let source = fs::read(path).unwrap();
        let bytes = scene::read(&source).unwrap();
        let original: Value = serde_json::from_slice(&source).unwrap();
        assert_eq!(serde_json::from_slice::<Value>(&bytes).unwrap(), original);
        assert_eq!(scene::encode(&bytes).unwrap(), bytes);
        count += 1;
    }
    assert!(count >= 10);
}

#[test]
fn scene_fields_and_steps_are_strict() {
    let bytes = serde_json::to_vec(&recipe()).unwrap();
    let with_bom = [b"\xef\xbb\xbf".as_slice(), &bytes].concat();
    assert_eq!(scene::read(&with_bom), scene::read(&bytes));
    for bad in [
        r#"["OrbitRingScene","A",[], "",1]"#,
        r#"{"format":"OrbitRingScene","version":1,"name":"A","steps":[["browser",""]],"text":""}"#,
        r#"{"format":"OrbitRingScene","version":1,"name":"A","name":"B","steps":[{"kind":"browser","value":""}],"text":""}"#,
        r#"{"format":"OrbitRingScene","version":1,"name":"A","steps":[{"kind":"browser","value":"","value":""}],"text":""}"#,
    ] {
        assert_eq!(scene::read(bad.as_bytes()), Err(Error::Format));
    }
    assert_eq!(scene::read(&[0xff]), Err(Error::Format));
    let mut scene = recipe();
    scene["text"] = json!("😀".repeat(2000));
    assert!(scene::read(scene.to_string().as_bytes()).is_ok());
    scene["text"] = json!("😀".repeat(2001));
    assert_eq!(scene::read(scene.to_string().as_bytes()), Err(Error::Text));
}

#[test]
fn check_file_limit_before_decoding_and_compact_size_before_export() {
    let mut bytes = serde_json::to_vec(&recipe()).unwrap();
    bytes.resize(LIMIT, b' ');
    assert!(scene::read(&bytes).is_ok());
    bytes.push(b' ');
    assert_eq!(scene::read(&bytes), Err(Error::Size));
    assert!(scene::encode(&bytes).is_ok());
    assert_eq!(
        scene::encode(&vec![b' '; orbit_core::profile::LOCAL_LIMIT + 1]),
        Err(Error::Size)
    );
}

#[test]
fn shared_scene_names_respect_original_graphemes_and_utf16_limit() {
    let cases: Value = serde_json::from_slice(CASES).unwrap();
    for case in cases["names"].as_array().unwrap() {
        let mut names = vec![case["requested"].clone()];
        names.extend_from_slice(case["existing"].as_array().unwrap());
        let bytes = scene::unique_name(&serde_json::to_vec(&names).unwrap()).unwrap();
        assert_eq!(bytes, case["expected"].as_str().unwrap().as_bytes());
    }
    assert_eq!(scene::unique_name(b"[]"), Err(Error::Format));
    assert_eq!(scene::unique_name(br#"["  "]"#), Err(Error::Name));
}

#[test]
fn shared_scenes_return_the_same_decision_on_read_and_export() {
    let cases: Value = serde_json::from_slice(CASES).unwrap();
    let samples = cases["cases"].as_array().unwrap();
    assert!(samples.len() >= 31);
    for case in samples {
        let bytes = serde_json::to_vec(&case["scene"]).unwrap();
        let outcome = scene::read(&bytes);
        assert_eq!(scene::encode(&bytes), outcome);
        let code = match outcome {
            Ok(data) => {
                assert_eq!(
                    serde_json::from_slice::<Value>(&data).unwrap(),
                    case["scene"]
                );
                0
            }
            Err(Error::Format) => -1,
            Err(Error::Size) => -3,
            Err(Error::Name) => -20,
            Err(Error::Text) => -21,
            Err(Error::Steps) => -22,
            Err(Error::Wait) => -23,
            Err(Error::Step(n)) => -30 - n as i64,
        };
        assert_eq!(Some(code), case["error"].as_i64(), "{}", case["id"]);
    }
}

#[test]
fn preflight_preserves_editor_numbers_and_blocks_partial_plans() {
    assert_eq!(scene::plan(b"[0,-2,500,0]").unwrap(), b"[1,3,4]");
    assert_eq!(scene::plan(b"[-1,-2,0,-1]").unwrap(), b"[-1,-4]");
    for invalid in [
        "[]",
        "[-2]",
        "[-3]",
        "[30001,0]",
        "[30000,30000,30000,30000,1,0]",
    ] {
        assert!(scene::plan(invalid.as_bytes()).is_err());
    }
    assert!(scene::plan(&serde_json::to_vec(&[0; 33][..]).unwrap()).is_err());
}
