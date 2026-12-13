use crate::Desk;

const SUPPORTED: &str = "petal's Windows support (winvd 0.0.49) needs Windows 11 24H2, build 26100.2605 or later";

fn fail(e: winvd::Error) -> String {
    format!("virtual desktop access failed ({e:?}). {SUPPORTED}.")
}

pub fn desktops() -> Result<Vec<Desk>, String> {
    winvd::get_desktops()
        .map_err(fail)?
        .iter()
        .enumerate()
        .map(|(i, d)| {
            Ok(Desk {
                id: format!("{:?}", d.get_id().map_err(fail)?),
                os_name: d.get_name().ok().filter(|n| !n.is_empty()),
                default_name: format!("Desktop {}", i + 1),
            })
        })
        .collect()
}

pub fn apply(index: usize, name: Option<&str>) -> Result<String, String> {
    winvd::get_desktop(index as u32 - 1)
        .set_name(name.unwrap_or_default())
        .map_err(fail)?;
    Ok("Task View shows the new name.".into())
}
