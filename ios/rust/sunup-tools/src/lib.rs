//! Sunup's Add-ons tab: a Java mod's jar carried over into a folder content mod, as the desktop
//! launcher's mod browser does it (`horizon_port_pack::check`). No code in the jar is run. A library of
//! its own, so the app can use it without loading the game.

use std::ffi::{CStr, CString, c_char};
use std::path::{Path, PathBuf};

use horizon_mod_package::{Package, find, mod_list};
use horizon_prepare::facts::{Sources, assemble};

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

/// Builds the game files in the folder `out` from the computed tables in `facts` and the player's
/// own client jar, asset index and asset store, without Java (docs/prepare-without-java.md). The
/// sounds are not assembled, so they must already be in `out`. Returns an error to free with
/// [`sunup_free`], or null when the game can start with nothing missing. Blocks: call it off the
/// main thread.
///
/// # Safety
/// Every argument is a valid NUL-terminated string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn sunup_assemble(
    facts: *const c_char,
    jar: *const c_char,
    index: *const c_char,
    store: *const c_char,
    out: *const c_char,
) -> *mut c_char {
    // SAFETY: the caller passes valid C strings.
    let path = |p| PathBuf::from(unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned());
    let (facts, jar, index, store, out) =
        (path(facts), path(jar), path(index), path(store), path(out));
    let built = std::panic::catch_unwind(|| build(&facts, &jar, &index, &store, &out))
        .unwrap_or_else(|_| Err("the game files could not be built".to_owned()));
    match built {
        Ok(()) => std::ptr::null_mut(),
        Err(error) => CString::new(error.replace('\0', ""))
            .unwrap_or_default()
            .into_raw(),
    }
}

fn build(facts: &Path, jar: &Path, index: &Path, store: &Path, out: &Path) -> Result<(), String> {
    let sources = Sources {
        facts,
        client_jar: jar,
        asset_index: index,
        assets_dir: Some(store),
    };
    assemble(&sources, out, &|_| {}, &|_| {})?;
    // `assemble` only logs an asset it could not add.
    let missing: Vec<_> = horizon_prepare::missing_extras(out)
        .into_iter()
        .map(|(_, what)| what)
        .collect();
    if missing.is_empty() {
        Ok(())
    } else {
        Err(format!("missing: {}", missing.join(", ")))
    }
}
