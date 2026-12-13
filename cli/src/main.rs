mod gnome;
mod macos;
mod store;
#[cfg(windows)]
mod windows;

#[cfg(target_os = "macos")]
use macos as os;
#[cfg(windows)]
use windows as os;
#[cfg(not(any(target_os = "macos", windows)))]
use gnome as os;

use std::process::ExitCode;
use store::Store;

/// A virtual desktop in the order the OS shows them.
pub struct Desk {
    pub id: String,
    pub os_name: Option<String>,
    pub default_name: String,
}

const USAGE: &str = "usage: petal list
       petal set <index> <name>    (an empty name goes back to the default)";

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    match run(&args) {
        Ok(out) => {
            print!("{out}");
            ExitCode::SUCCESS
        }
        Err(e) => {
            eprintln!("petal: {e}");
            ExitCode::FAILURE
        }
    }
}

fn run(args: &[String]) -> Result<String, String> {
    match args {
        [cmd] if cmd == "list" => {
            let store = Store::load(store::default_path()?)?;
            Ok(list(&os::desktops()?, &store))
        }
        [cmd, index, name @ ..] if cmd == "set" => {
            let index = parse_index(index)?;
            let desks = os::desktops()?;
            let desk = desks
                .get(index - 1)
                .ok_or_else(|| format!("there is no desktop {index}; `petal list` shows {}", desks.len()))?;
            let mut store = Store::load(store::default_path()?)?;
            let stored = store.rename(&desk.id, &name.join(" "));
            store.save()?;
            let note = os::apply(index, stored.as_deref())?;
            let shown = stored.as_deref().unwrap_or(&desk.default_name);
            Ok(format!("{index}  {shown}\n{note}\n"))
        }
        [flag] if flag == "-h" || flag == "--help" => Ok(format!("{USAGE}\n")),
        _ => Err(USAGE.into()),
    }
}

fn parse_index(text: &str) -> Result<usize, String> {
    text.parse::<usize>()
        .ok()
        .filter(|n| *n >= 1)
        .ok_or_else(|| format!("index must be a number from 1, got {text:?}"))
}

/// The tool's name wins, then the one the OS already has, then "Desktop N".
fn list(desks: &[Desk], store: &Store) -> String {
    desks
        .iter()
        .enumerate()
        .map(|(i, d)| {
            let name = store.name(&d.id).or(d.os_name.as_deref()).unwrap_or(&d.default_name);
            format!("{}  {name}  ({})\n", i + 1, d.id)
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn desk(id: &str, os_name: Option<&str>, n: usize) -> Desk {
        Desk { id: id.into(), os_name: os_name.map(Into::into), default_name: format!("Desktop {n}") }
    }

    #[test]
    fn list_prefers_stored_then_os_then_default() {
        let dir = std::env::temp_dir().join(format!("petal-test-{}-list", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let mut store = Store::load(dir.join("labels.json")).unwrap();
        store.rename("a", "Mine");
        let out = list(&[desk("a", Some("Theirs"), 1), desk("b", Some("Theirs"), 2), desk("c", None, 3)], &store);
        assert_eq!(out, "1  Mine  (a)\n2  Theirs  (b)\n3  Desktop 3  (c)\n");
    }

    #[test]
    fn index_is_one_based() {
        assert_eq!(parse_index("2"), Ok(2));
        assert!(parse_index("0").is_err());
        assert!(parse_index("-1").is_err());
        assert!(parse_index("two").is_err());
    }

    #[test]
    fn bad_arguments_print_usage() {
        assert_eq!(run(&[]), Err(USAGE.into()));
        assert_eq!(run(&["set".into()]), Err(USAGE.into()));
    }
}
