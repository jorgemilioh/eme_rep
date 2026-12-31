//! Llevar un archivo a la papelera de reciclaje. En Android lo hace el sistema.

use std::path::Path;

/// `false` si no se pudo o si el usuario dijo que no.
///
/// Donde no hay papelera, como en un disco de red, Windows avisa de que se borrará del todo y
/// pregunta.
#[cfg(windows)]
pub fn discard(path: &Path) -> bool {
    use std::{mem, os::windows::ffi::OsStrExt, ptr};
    use windows_sys::Win32::UI::{
        Shell::{
            FO_DELETE, FOF_ALLOWUNDO, FOF_NOCONFIRMATION, FOF_NOERRORUI, FOF_SILENT,
            FOF_WANTNUKEWARNING, SHFILEOPSTRUCTW, SHFileOperationW,
        },
        WindowsAndMessaging::GetForegroundWindow,
    };

    // Con una ruta a medias no usaría la papelera.
    let Ok(path) = std::path::absolute(path) else {
        return false;
    };
    // Es una lista de rutas: acaba en dos ceros.
    let from: Vec<u16> = path.as_os_str().encode_wide().chain([0, 0]).collect();
    // SAFETY: los campos que quedan a cero son opcionales, y `from` vive hasta el final.
    let failed = unsafe {
        let mut order: SHFILEOPSTRUCTW = mem::zeroed();
        order.hwnd = GetForegroundWindow();
        order.wFunc = FO_DELETE;
        order.pFrom = from.as_ptr();
        order.pTo = ptr::null();
        order.fFlags =
            (FOF_ALLOWUNDO | FOF_NOCONFIRMATION | FOF_NOERRORUI | FOF_SILENT | FOF_WANTNUKEWARNING)
                as u16;
        SHFileOperationW(&mut order)
    };
    failed == 0 && matches!(path.try_exists(), Ok(false))
}

#[cfg(not(windows))]
pub fn discard(_: &Path) -> bool {
    false
}

#[cfg(all(test, windows))]
mod tests {
    use super::*;

    /// Deja un archivo en la papelera de verdad: `cargo test papelera -- --ignored`.
    #[test]
    #[ignore]
    fn va_a_la_papelera() {
        let dir = tempfile::tempdir().unwrap();
        let song = dir.path().join("prueba de papelera ñ.txt");
        std::fs::write(&song, "nada").unwrap();
        // Como la tiene el reproductor mientras suena.
        let _open = std::fs::File::open(&song).unwrap();
        assert!(discard(&song));
        assert!(!song.exists());
        assert!(!discard(&song));
    }
}
