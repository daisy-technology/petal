#![cfg_attr(not(target_os = "linux"), allow(dead_code))]

use crate::Desk;
use std::process::Command;

const SCHEMA: &str = "org.gnome.desktop.wm.preferences";

/// GNOME numbers workspaces by position only, so the id is the position.
pub fn desktops() -> Result<Vec<Desk>, String> {
    let names = parse_strv(&gsettings(&["get", SCHEMA, "workspace-names"])?)?;
    let count: usize = gsettings(&["get", SCHEMA, "num-workspaces"])?
        .trim()
        .parse()
        .map_err(|_| "num-workspaces is not a number".to_string())?;
    Ok((1..=count.max(names.len()))
        .map(|n| Desk {
            id: format!("gnome-workspace-{n}"),
            os_name: names.get(n - 1).filter(|s| !s.is_empty()).cloned(),
            default_name: format!("Workspace {n}"),
        })
        .collect())
}

/// Sets one entry of `workspace-names`, padding with blanks; other entries stay as they are.
pub fn apply(index: usize, name: Option<&str>) -> Result<String, String> {
    let mut names = parse_strv(&gsettings(&["get", SCHEMA, "workspace-names"])?)?;
    if names.len() < index {
        names.resize(index, String::new());
    }
    names[index - 1] = name.unwrap_or_default().to_string();
    while names.last().is_some_and(String::is_empty) {
        names.pop();
    }
    gsettings(&["set", SCHEMA, "workspace-names", &format_strv(&names)])?;
    Ok("GNOME's overview shows these names only with an extension; the top bar and keyboard switcher read them.".into())
}

fn gsettings(args: &[&str]) -> Result<String, String> {
    let out = Command::new("gsettings")
        .args(args)
        .output()
        .map_err(|e| format!("can't run gsettings ({e}); petal needs GNOME on Linux"))?;
    if !out.status.success() {
        return Err(format!("gsettings {}: {}", args.join(" "), String::from_utf8_lossy(&out.stderr).trim()));
    }
    Ok(String::from_utf8_lossy(&out.stdout).into_owned())
}

/// Reads GVariant's printed `as`: `['a', "b'c"]` or `@as []`.
pub fn parse_strv(text: &str) -> Result<Vec<String>, String> {
    let bad = || format!("unexpected workspace-names value: {}", text.trim());
    let body = text.trim().trim_start_matches("@as").trim();
    let inner = body.strip_prefix('[').and_then(|b| b.strip_suffix(']')).ok_or_else(bad)?;
    let mut out = Vec::new();
    let mut chars = inner.chars().peekable();
    loop {
        while chars.peek().is_some_and(|c| c.is_whitespace() || *c == ',') {
            chars.next();
        }
        let Some(quote) = chars.next() else { return Ok(out) };
        if quote != '\'' && quote != '"' {
            return Err(bad());
        }
        let mut s = String::new();
        loop {
            match chars.next().ok_or_else(bad)? {
                '\\' => s.push(chars.next().ok_or_else(bad)?),
                c if c == quote => break,
                c => s.push(c),
            }
        }
        out.push(s);
    }
}

pub fn format_strv(names: &[String]) -> String {
    let quoted: Vec<String> = names
        .iter()
        .map(|n| format!("'{}'", n.replace('\\', "\\\\").replace('\'', "\\'")))
        .collect();
    format!("[{}]", quoted.join(", "))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_what_gsettings_prints() {
        assert_eq!(parse_strv("@as []\n").unwrap(), Vec::<String>::new());
        assert_eq!(parse_strv("['Work', 'Mail']\n").unwrap(), ["Work", "Mail"]);
        assert_eq!(parse_strv(r#"["It's", 'a\\b', '']"#).unwrap(), ["It's", r"a\b", ""]);
        assert!(parse_strv("garbage").is_err());
        assert!(parse_strv("['open").is_err());
    }

    #[test]
    fn formats_and_round_trips() {
        let names = vec!["It's".to_string(), r"a\b".into(), "".into(), "ไทย".into()];
        assert_eq!(format_strv(&names), r"['It\'s', 'a\\b', '', 'ไทย']");
        assert_eq!(parse_strv(&format_strv(&names)).unwrap(), names);
    }
}
