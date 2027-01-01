// Publish interoperable image formats and an optional editable annotation together.
use anyhow::{Result, ensure};
use raw_window_handle::{HasWindowHandle, RawWindowHandle};
use windows_sys::Win32::{
    Foundation::{GlobalFree, HGLOBAL, HWND},
    System::{DataExchange::*, Memory::*},
};

const CF_DIB: u32 = 8;
fn format(name: &str) -> u32 {
    let wide: Vec<_> = name.encode_utf16().chain(Some(0)).collect();
    unsafe { RegisterClipboardFormatW(wide.as_ptr()) }
}

struct Clipboard;
impl Clipboard {
    fn open(owner: HWND) -> Result<Self> {
        for attempt in 0..6 {
            if unsafe { OpenClipboard(owner) } != 0 {
                return Ok(Self);
            }
            if attempt < 5 {
                std::thread::sleep(std::time::Duration::from_millis(10));
            }
        }
        anyhow::bail!("Clipboard busy")
    }
}
impl Drop for Clipboard {
    fn drop(&mut self) {
        unsafe {
            CloseClipboard();
        }
    }
}

struct Block(HGLOBAL);
impl Block {
    fn new(bytes: &[u8]) -> Result<Self> {
        // Allocate before clearing the previous clipboard. Keep ownership until
        // SetClipboardData succeeds, including on partial write errors.
        unsafe {
            let h = GlobalAlloc(GMEM_MOVEABLE | GMEM_ZEROINIT, bytes.len());
            ensure!(!h.is_null());
            let block = Self(h);
            let dest = GlobalLock(h);
            ensure!(!dest.is_null());
            std::ptr::copy_nonoverlapping(bytes.as_ptr(), dest.cast(), bytes.len());
            GlobalUnlock(h);
            Ok(block)
        }
    }
    fn publish(self, kind: u32) -> Result<()> {
        ensure!(kind != 0 && !unsafe { SetClipboardData(kind, self.0) }.is_null());
        std::mem::forget(self);
        Ok(())
    }
}
impl Drop for Block {
    fn drop(&mut self) {
        unsafe {
            GlobalFree(self.0);
        }
    }
}

// BITMAPINFOHEADER followed by bottom-up BGRX rows. Preserve transparency in
// PNG and composite onto white for older applications that ignore alpha.
fn dib(png: &[u8]) -> Result<Vec<u8>> {
    let img = image::load_from_memory_with_format(png, image::ImageFormat::Png)?.into_rgba8();
    let (width, height) = img.dimensions();
    let mut bytes = Vec::with_capacity(40 + img.len());
    for field in [
        40,
        width,
        height,
        (32 << 16) | 1,
        0,
        img.len() as u32,
        0,
        0,
        0,
        0,
    ] {
        bytes.extend_from_slice(&field.to_le_bytes());
    }
    for row in img.as_raw().chunks_exact(width as usize * 4).rev() {
        for px in row.as_chunks::<4>().0 {
            let c = |v: u8| 255 - (((255 - v) as u16 * px[3] as u16 + 127) / 255) as u8;
            bytes.extend_from_slice(&[c(px[2]), c(px[1]), c(px[0]), 0]);
        }
    }
    Ok(bytes)
}
pub fn write(w: &gpui::Window, png: &[u8], mark: Option<&str>) -> Result<()> {
    let RawWindowHandle::Win32(handle) = HasWindowHandle::window_handle(w)
        .map_err(|_| anyhow::anyhow!("No HWND"))?
        .as_raw()
    else {
        anyhow::bail!("No window")
    };
    write_to(handle.hwnd.get() as _, png, mark)
}
fn write_to(owner: HWND, png: &[u8], mark: Option<&str>) -> Result<()> {
    let image = Block::new(png)?;
    let bitmap = Block::new(&dib(png)?)?;
    let annotation = mark.map(|s| Block::new(s.as_bytes())).transpose()?;
    let png_format = format("PNG");
    ensure!(png_format != 0);
    let _guard = Clipboard::open(owner)?;
    ensure!(unsafe { EmptyClipboard() } != 0);
    image.publish(png_format)?;
    bitmap.publish(CF_DIB)?;
    if let Some(data) = annotation {
        data.publish(format("Capto.Annotation.v1"))?;
    }
    Ok(())
}

pub fn annotation() -> Option<String> {
    let kind = format("Capto.Annotation.v1");
    if kind == 0 || unsafe { IsClipboardFormatAvailable(kind) } == 0 {
        return None;
    }
    let _guard = Clipboard::open(std::ptr::null_mut()).ok()?;
    // Read only on an explicit paste. Copy bounded bytes before releasing the
    // clipboard, then let the caller validate the untrusted annotation.
    unsafe {
        let handle = GetClipboardData(kind);
        if handle.is_null() {
            return None;
        }
        let len = GlobalSize(handle);
        if !(1..=16 * 1024 * 1024).contains(&len) {
            return None;
        }
        let ptr = GlobalLock(handle);
        if ptr.is_null() {
            return None;
        }
        let bytes = std::slice::from_raw_parts(ptr.cast::<u8>(), len);
        let result = std::str::from_utf8(bytes)
            .ok()
            .map(|s| s.trim_end_matches('\0').to_string());
        GlobalUnlock(handle);
        result
    }
}
#[test]
fn dib_has_bottom_up_color_and_opaque_fallback() {
    let mut pixels = tiny_skia::Pixmap::new(1, 2).unwrap();
    pixels.data_mut()[..4].copy_from_slice(&[255, 0, 0, 255]);
    let bytes = dib(&pixels.encode_png().unwrap()).unwrap();
    assert_eq!(&bytes[12..16], &[1, 0, 32, 0]);
    assert_eq!(&bytes[40..], &[255, 255, 255, 0, 0, 0, 255, 0]);
}

#[test]
fn windows_ci_copies_both_formats_without_losing_annotation() {
    if std::env::var("GITHUB_ACTIONS").as_deref() != Ok("true") {
        return;
    }
    use std::ptr::null_mut;
    use windows_sys::Win32::UI::WindowsAndMessaging::*;
    let class: Vec<u16> = "STATIC".encode_utf16().chain(Some(0)).collect();
    // Use an isolated HWND on the hosted runner. Never touch a developer clipboard.
    unsafe {
        let hwnd = CreateWindowExW(
            0,
            class.as_ptr(),
            null_mut(),
            0,
            0,
            0,
            1,
            1,
            null_mut(),
            null_mut(),
            null_mut(),
            null_mut(),
        );
        assert!(!hwnd.is_null());
        let png = tiny_skia::Pixmap::new(7, 9).unwrap().encode_png().unwrap();
        write_to(hwnd, &png, Some("註解")).unwrap();
        assert_eq!(annotation().as_deref(), Some("註解"));
        assert_ne!(IsClipboardFormatAvailable(format("PNG")), 0);
        let guard = Clipboard::open(hwnd).unwrap();
        let h = GetClipboardData(CF_DIB);
        assert!(!h.is_null() && GlobalSize(h) >= 40 + 7 * 9 * 4);
        let ptr = GlobalLock(h);
        assert!(!ptr.is_null());
        assert_eq!(
            &std::slice::from_raw_parts(ptr.cast::<u32>(), 3),
            &[40, 7, 9]
        );
        GlobalUnlock(h);
        drop(guard);
        write_to(hwnd, &png, None).unwrap();
        assert!(annotation().is_none());
        DestroyWindow(hwnd);
    }
}
