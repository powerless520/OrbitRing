//! Clients supply a token row followed by normalized title, spelling, initials and aliases.
//! Return only indexes so execution, scope filtering and private history stay with the host.
pub fn rank(input: &[u8]) -> Result<Vec<u8>, &'static str> {
    let rows: Vec<Vec<String>> = serde_json::from_slice(input).map_err(|_| "input")?;
    let (terms, entries) = rows.split_first().ok_or("terms")?;
    if terms.len() > 64 || entries.len() > 20000 || entries.iter().any(|v| v.len() != 4) {
        return Err("shape");
    }
    let mut hits = Vec::new();
    'entry: for (index, fields) in entries.iter().enumerate() {
        let mut score = 0;
        for term in terms {
            score += if fields[0] == *term {
                0
            } else if fields[0].starts_with(term)
                || (fields[2] == *term && fields[3].split_whitespace().any(|word| word == term))
            {
                1
            } else if fields[0].contains(term) || fields[2] == *term {
                2
            } else if fields[1].starts_with(term) || fields[2].starts_with(term) {
                3
            } else if fields[3].contains(term) {
                4
            } else if fields[1].contains(term) {
                5
            } else {
                continue 'entry;
            };
        }
        hits.push((score, index));
    }
    hits.sort_unstable();
    let indexes: Vec<_> = hits.iter().take(60).map(|h| h.1).collect();
    serde_json::to_vec(&indexes).map_err(|_| "output")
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
