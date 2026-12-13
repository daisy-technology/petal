use serde_json::{Map, Value};
use std::fs;
use std::path::{Path, PathBuf};

pub const MAX_LENGTH: usize = 32;

/// Names keyed by desktop id, in the same `labels.json` the Mac app reads.
/// Other fields (the app's `color`) and unknown entries are kept as they are.
pub struct Store {
    path: PathBuf,
    entries: Map<String, Value>,
}

impl Store {
    pub fn load(path: PathBuf) -> Result<Self, String> {
        let entries = match fs::read(&path) {
            Ok(bytes) => match serde_json::from_slice::<Value>(&bytes) {
                Ok(Value::Object(map)) => map,
                _ => {
                    return Err(format!(
                        "{} is not a names file petal can read; fix or move it, nothing was changed",
                        path.display()
                    ));
                }
            },
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => Map::new(),
            Err(e) => return Err(format!("can't read {}: {e}", path.display())),
        };
        Ok(Store { path, entries })
    }

    pub fn name(&self, id: &str) -> Option<&str> {
        self.entries.get(id)?.get("name")?.as_str()
    }

    /// Trims and caps at `MAX_LENGTH` characters; blank input clears the name.
    /// Returns the name stored, or None when it was cleared.
    pub fn rename(&mut self, id: &str, input: &str) -> Option<String> {
        let trimmed: String = input.trim().chars().take(MAX_LENGTH).collect();
        let entry = self
            .entries
            .entry(id.to_string())
            .or_insert_with(|| Value::Object(Map::new()));
        if !entry.is_object() {
            *entry = Value::Object(Map::new());
        }
        let fields = entry.as_object_mut().expect("entry is an object");
        if trimmed.is_empty() {
            fields.remove("name");
        } else {
            fields.insert("name".into(), Value::String(trimmed.clone()));
        }
        if fields.is_empty() {
            self.entries.remove(id);
        }
        (!trimmed.is_empty()).then_some(trimmed)
    }

    /// Writes to a temporary file and renames it over the old one, so a crash
    /// never leaves half a file and the Mac app sees one change.
    pub fn save(&self) -> Result<(), String> {
        let dir = self.path.parent().unwrap_or(Path::new("."));
        fs::create_dir_all(dir).map_err(|e| format!("can't create {}: {e}", dir.display()))?;
        let tmp = self.path.with_extension("json.tmp");
        let body = serde_json::to_vec(&self.entries).map_err(|e| e.to_string())?;
        fs::write(&tmp, body).map_err(|e| format!("can't write {}: {e}", tmp.display()))?;
        fs::rename(&tmp, &self.path).map_err(|e| format!("can't replace {}: {e}", self.path.display()))
    }
}

/// `~/Library/Application Support/Petal` on macOS, `%APPDATA%\Petal` on Windows,
/// `$XDG_CONFIG_HOME/petal` (or `~/.config/petal`) elsewhere.
pub fn default_path() -> Result<PathBuf, String> {
    let env = |k: &str| std::env::var_os(k).filter(|v| !v.is_empty()).map(PathBuf::from);
    let dir = if let Some(dir) = env("PETAL_CONFIG_DIR") {
        dir
    } else if cfg!(target_os = "macos") {
        env("HOME").ok_or("HOME is not set")?.join("Library/Application Support/Petal")
    } else if cfg!(windows) {
        env("APPDATA").ok_or("APPDATA is not set")?.join("Petal")
    } else if let Some(xdg) = env("XDG_CONFIG_HOME") {
        xdg.join("petal")
    } else {
        env("HOME").ok_or("HOME is not set")?.join(".config/petal")
    };
    Ok(dir.join("labels.json"))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("petal-test-{}-{name}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        dir.join("labels.json")
    }

    #[test]
    fn rename_trims_caps_and_clears() {
        let mut s = Store::load(temp("rules")).unwrap();
        assert_eq!(s.rename("a", "  Design  ").as_deref(), Some("Design"));
        assert_eq!(s.name("a"), Some("Design"));
        assert_eq!(s.rename("a", &"x".repeat(40)).unwrap().chars().count(), MAX_LENGTH);
        assert_eq!(s.rename("a", "   "), None);
        assert_eq!(s.name("a"), None);
        assert!(!s.entries.contains_key("a"));
    }

    #[test]
    fn keeps_the_mac_apps_color_and_unknown_entries() {
        let path = temp("keep");
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(&path, r##"{"a":{"name":"Old","color":"#FF8800"},"b":{"color":"teal"}}"##).unwrap();
        let mut s = Store::load(path.clone()).unwrap();
        s.rename("a", "");
        s.rename("b", "Mail");
        s.save().unwrap();
        let back: Value = serde_json::from_slice(&fs::read(&path).unwrap()).unwrap();
        assert_eq!(back["a"], serde_json::json!({"color": "#FF8800"}));
        assert_eq!(back["b"], serde_json::json!({"color": "teal", "name": "Mail"}));
    }

    #[test]
    fn refuses_a_corrupt_file_instead_of_overwriting_it() {
        let path = temp("corrupt");
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(&path, "not json").unwrap();
        assert!(Store::load(path.clone()).is_err());
        assert_eq!(fs::read_to_string(&path).unwrap(), "not json");
    }

    #[test]
    fn missing_file_is_empty_and_save_creates_it() {
        let path = temp("missing");
        let mut s = Store::load(path.clone()).unwrap();
        s.rename("x", "Work");
        s.save().unwrap();
        assert_eq!(Store::load(path).unwrap().name("x"), Some("Work"));
    }
}
