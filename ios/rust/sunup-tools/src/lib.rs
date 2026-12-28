//! Sunup's Add-ons tab: a Java mod's jar carried over into a folder content mod, as the desktop
//! launcher's mod browser does it (`horizon_port_pack::check`). No code in the jar is run. A library of
//! its own, so the app can use it without loading the game.

use std::ffi::{CStr, CString, c_char};
use std::path::PathBuf;

use horizon_mod_package::{Package, find, mod_list};

/// Checks the jar at `jar` and carries what ports into the folder `out`. Returns JSON to free
/// with [`sunup_free`]: the check, or `{"error": "..."}`. Blocks: call it off the main
/// thread.
///
/// # Safety
/// `jar` and `out` are valid NUL-terminated strings.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn sunup_convert_mod(
    jar: *const c_char,
    out: *const c_char,
) -> *mut c_char {
    // SAFETY: the caller passes valid C strings.
    let path = |p| PathBuf::from(unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned());
    let (jar, out) = (path(jar), path(out));
    let checked = std::panic::catch_unwind(|| horizon_port_pack::check::check(&jar, &out))
        .unwrap_or_else(|_| Err("the converter stopped on this file".to_owned()))
        .and_then(|check| serde_json::to_string(&check).map_err(|e| e.to_string()));
    let json = checked.unwrap_or_else(|error| serde_json::json!({ "error": error }).to_string());
    // JSON escapes NUL, so this holds none.
    CString::new(json).unwrap_or_default().into_raw()
}

/// Every mod the game would find in `home`, on or off, as JSON to free with [`sunup_free`]:
/// `[{"path", "id", "namespaces"}]`, the id being one of the namespaces. The game refuses two mods
/// that share any.
///
/// # Safety
/// `home` is a valid NUL-terminated string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn sunup_mods(home: *const c_char) -> *mut c_char {
    // SAFETY: the caller passes a valid C string.
    let home = PathBuf::from(unsafe { CStr::from_ptr(home) }.to_string_lossy().into_owned());
    let mods = std::panic::catch_unwind(|| {
        [mod_list::DIR, mod_list::NATIVE_DIR]
            .iter()
            .flat_map(|dir| find(&home.join(dir)))
            .filter_map(|path| {
                let manifest = Package::read(&path).ok()?.manifest;
                Some(serde_json::json!({
                    "path": path.to_string_lossy(),
                    "id": manifest.id,
                    "namespaces": manifest.owned_namespaces().collect::<Vec<_>>(),
                }))
            })
            .collect::<Vec<_>>()
    });
    let json = mods.map_or_else(|_| "null".to_owned(), |m| serde_json::json!(m).to_string());
    CString::new(json).unwrap_or_default().into_raw()
}

/// Frees a string [`sunup_convert_mod`] or [`sunup_mods`] returned.
///
/// # Safety
/// `text` came from one of them and is freed once; null is ignored.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn sunup_free(text: *mut c_char) {
    if !text.is_null() {
        // SAFETY: made by `CString::into_raw` above.
        drop(unsafe { CString::from_raw(text) });
    }
}
