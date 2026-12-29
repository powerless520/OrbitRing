//! Clients supply a token row followed by normalized title, spelling, initials and aliases.
//! Return only indexes so execution, scope filtering and private history stay with the host.
use serde::Deserialize;
use std::borrow::Cow;

// Most fields contain no JSON escapes. Borrow those directly from this call's
// input buffer instead of allocating a String per field and per keystroke.
#[derive(Deserialize)]
struct Field<'a>(#[serde(borrow)] Cow<'a, str>);

pub fn rank(input: &[u8]) -> Result<Vec<u8>, &'static str> {
    let rows: Vec<Vec<Field<'_>>> = serde_json::from_slice(input).map_err(|_| "input")?;
    let (terms, entries) = rows.split_first().ok_or("terms")?;
    if terms.len() > 64 || entries.len() > 20000 {
        return Err("shape");
    }
    let mut hits = Vec::new();
    'entry: for (index, fields) in entries.iter().enumerate() {
        let [Field(name), Field(spelling), Field(initials), Field(aliases)] = fields.as_slice()
        else {
            return Err("shape");
        };
        let mut score = 0;
        for Field(query) in terms {
            let term = query.as_ref();
            score += if name == term {
                0
            } else if name.starts_with(term)
                || (initials == term && aliases.split_whitespace().any(|word| word == term))
            {
                1
            } else if name.contains(term) || initials == term {
                2
            } else if spelling.starts_with(term) || initials.starts_with(term) {
                3
            } else if aliases.contains(term) {
                4
            } else if spelling.contains(term) {
                5
            } else {
                continue 'entry;
            };
        }
        hits.push((score, index));
    }
    // Include the source index in both comparisons to keep ties deterministic.
    const LIMIT: usize = 60;
    if hits.len() > LIMIT {
        hits.select_nth_unstable(LIMIT);
        hits.truncate(LIMIT);
    }
    hits.sort_unstable();
    let indexes: Vec<_> = hits.into_iter().map(|(_, index)| index).collect();
    serde_json::to_vec(&indexes).map_err(|_| "output")
}

#[test]
fn escaped_fields_and_late_exact_hits_keep_the_same_order() {
    let mut rows = vec![vec!["a\"b"]];
    for _ in 0..120 {
        rows.push(vec!["a\"bc", "", "", "dir\\path"]);
    }
    rows.push(vec!["a\"b", "", "", ""]);
    let output = rank(&serde_json::to_vec(&rows).unwrap()).unwrap();
    let hits: Vec<usize> = serde_json::from_slice(&output).unwrap();
    assert_eq!(hits, std::iter::once(120).chain(0..59).collect::<Vec<_>>());
}

#[test]
fn matches_all_terms_and_breaks_ties_by_source_order() {
    let rows = r#"[["zb","窗口"],["左半屏","zuobanping","zbp","窗口"],["zb","","","窗口"],["zb","","","窗口"],["zb","","",""]]"#;
    assert_eq!(rank(rows.as_bytes()).unwrap(), b"[1,2,0]");
    assert!(rank(br#"[[],["bad"]]"#).is_err());
    let initials = r#"[["zd"],["最大化","zuidahua","zdh",""],["置顶","zhiding","zd",""]]"#;
    assert_eq!(rank(initials.as_bytes()).unwrap(), b"[1,0]");
    let shortcut = r#"[["zd"],["终端","zhongduan","zd",""],["置顶","zhiding","zd","zd qxzd"],["zd","","",""]]"#;
    assert_eq!(rank(shortcut.as_bytes()).unwrap(), b"[2,1,0]");
}
