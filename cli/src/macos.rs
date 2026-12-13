#![cfg_attr(not(target_os = "macos"), allow(dead_code))]

use crate::Desk;

/// One display as `CGSCopyManagedDisplaySpaces` lists it: (space type, uuid) in Mission Control order.
pub type Display = Vec<(i64, String)>;

/// Mission Control numbers only normal Desktops (type 0), per display; full-screen apps are skipped.
pub fn number(displays: &[Display]) -> Vec<Desk> {
    displays
        .iter()
        .flat_map(|spaces| {
            spaces
                .iter()
                .filter(|(kind, uuid)| *kind == 0 && !uuid.is_empty())
                .enumerate()
                .map(|(i, (_, uuid))| Desk {
                    id: uuid.clone(),
                    os_name: None,
                    default_name: format!("Desktop {}", i + 1),
                })
        })
        .collect()
}

pub fn apply(_index: usize, _name: Option<&str>) -> Result<String, String> {
    Ok("macOS has no API for Mission Control's labels; Petal.app shows this name in the menu bar, \
        on the wallpaper and over Mission Control."
        .into())
}

#[cfg(target_os = "macos")]
pub fn desktops() -> Result<Vec<Desk>, String> {
    Ok(number(&skylight::read()?))
}

/// Reads Spaces through the private SkyLight calls Petal.app uses. Only reads:
/// petal never calls SLSSpaceSetName / CGSSpaceSetName, which the Dock ignores
/// and which overwrites the Space's uuid.
#[cfg(target_os = "macos")]
mod skylight {
    use super::Display;
    use core_foundation::array::CFArray;
    use core_foundation::base::{CFType, TCFType};
    use core_foundation::dictionary::CFDictionary;
    use core_foundation::number::CFNumber;
    use core_foundation::string::CFString;
    use std::ffi::{c_char, c_int, c_void};

    unsafe extern "C" {
        fn dlopen(path: *const c_char, mode: c_int) -> *mut c_void;
        fn dlsym(handle: *mut c_void, symbol: *const c_char) -> *mut c_void;
    }

    type MainConnection = unsafe extern "C" fn() -> c_int;
    type CopyDisplaySpaces = unsafe extern "C" fn(c_int) -> *const c_void;

    fn get(dict: &CFDictionary<CFString, CFType>, key: &'static str) -> Option<CFType> {
        dict.find(CFString::from_static_string(key)).map(|v| v.clone())
    }

    pub fn read() -> Result<Vec<Display>, String> {
        let unavailable = || "macOS didn't return its Spaces list (private SkyLight call unavailable)".to_string();
        let raw = unsafe {
            let lib = dlopen(c"/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight".as_ptr(), 1);
            if lib.is_null() {
                return Err(unavailable());
            }
            let main = dlsym(lib, c"CGSMainConnectionID".as_ptr());
            let copy = dlsym(lib, c"CGSCopyManagedDisplaySpaces".as_ptr());
            if main.is_null() || copy.is_null() {
                return Err(unavailable());
            }
            let main: MainConnection = std::mem::transmute(main);
            let copy: CopyDisplaySpaces = std::mem::transmute(copy);
            let raw = copy(main());
            if raw.is_null() {
                return Err(unavailable());
            }
            CFArray::<CFType>::wrap_under_create_rule(raw as _)
        };
        Ok(raw
            .iter()
            .filter_map(|d| d.downcast::<CFDictionary>())
            .map(|d| unsafe { CFDictionary::<CFString, CFType>::wrap_under_get_rule(d.as_concrete_TypeRef()) })
            .map(|display| {
                let spaces = get(&display, "Spaces").and_then(|s| s.downcast::<CFArray>());
                spaces
                    .map(|spaces| {
                        spaces
                            .iter()
                            .filter_map(|s| {
                                let s = unsafe { CFType::wrap_under_get_rule(*s) }.downcast::<CFDictionary>()?;
                                let s = unsafe { CFDictionary::<CFString, CFType>::wrap_under_get_rule(s.as_concrete_TypeRef()) };
                                let kind = get(&s, "type")?.downcast::<CFNumber>()?.to_i64()?;
                                let uuid = get(&s, "uuid")?.downcast::<CFString>()?.to_string();
                                Some((kind, uuid))
                            })
                            .collect()
                    })
                    .unwrap_or_default()
            })
            .collect())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ids(desks: &[Desk]) -> Vec<(&str, &str)> {
        desks.iter().map(|d| (d.id.as_str(), d.default_name.as_str())).collect()
    }

    #[test]
    fn numbers_per_display_and_skips_full_screen() {
        let displays = vec![
            vec![(0, "a".into()), (4, "fs".into()), (0, "b".into())],
            vec![(0, "c".into()), (0, String::new())],
        ];
        assert_eq!(ids(&number(&displays)), [("a", "Desktop 1"), ("b", "Desktop 2"), ("c", "Desktop 1")]);
        assert!(number(&[]).is_empty());
    }
}
