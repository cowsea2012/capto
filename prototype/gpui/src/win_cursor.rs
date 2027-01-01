// One editor HWND per UI thread. The subclass stores no borrowed Rust pointers.
use gpui::{Bounds, Pixels};
use std::{cell::RefCell, ptr::null_mut};
use windows_sys::Win32::{
    Foundation::{HWND, POINT},
    Graphics::Gdi::{
        BITMAPINFO, BITMAPINFOHEADER, CreateBitmap, CreateDIBSection, DIB_RGB_COLORS, DeleteObject,
        ScreenToClient,
    },
    UI::{
        Shell::{DefSubclassProc, RemoveWindowSubclass, SetWindowSubclass},
        WindowsAndMessaging::*,
    },
};
#[derive(Default)]
struct Arrow {
    hwnd: HWND,
    rect: [i32; 4],
    ink: Option<u32>,
    cursor: HCURSOR,
    size: i32,
}
thread_local! {static ARROW: RefCell<Arrow> = RefCell::default();}
impl Drop for Arrow {
    fn drop(&mut self) {
        if !self.cursor.is_null() {
            // Only handles created by this module are owned.
            unsafe {
                DestroyCursor(self.cursor);
            }
        }
    }
}
fn make_cursor(n: i32, color: u32) -> HCURSOR {
    let (image, x_hotspot, y_hotspot) = crate::page::arrow_pointer(n as u32, color);
    // A top-down 32-bit DIB keeps anti-aliased premultiplied BGRA pixels.
    let info = BITMAPINFO {
        bmiHeader: BITMAPINFOHEADER {
            biSize: std::mem::size_of::<BITMAPINFOHEADER>() as u32,
            biWidth: n,
            biHeight: -n,
            biPlanes: 1,
            biBitCount: 32,
            ..Default::default()
        },
        ..Default::default()
    };
    let mask = vec![0u8; (((n + 15) / 16) * 2 * n) as usize];
    unsafe {
        let mut bits = null_mut();
        let rgb = CreateDIBSection(null_mut(), &info, DIB_RGB_COLORS, &mut bits, null_mut(), 0);
        if rgb.is_null() {
            return null_mut();
        }
        let pixels = std::slice::from_raw_parts_mut(bits.cast::<u8>(), image.data().len());
        pixels.copy_from_slice(image.data());
        for pixel in pixels.as_chunks_mut::<4>().0 {
            pixel.swap(0, 2);
        }
        let mono = CreateBitmap(n, n, 1, 1, mask.as_ptr().cast());
        let result = if mono.is_null() {
            null_mut()
        } else {
            CreateIconIndirect(&ICONINFO {
                fIcon: 0,
                xHotspot: x_hotspot,
                yHotspot: y_hotspot,
                hbmMask: mono,
                hbmColor: rgb,
            })
        };
        DeleteObject(rgb);
        if !mono.is_null() {
            DeleteObject(mono);
        }
        result
    }
}
fn apply(hwnd: HWND) -> bool {
    ARROW.with(|state| {
        let Ok(a) = state.try_borrow() else {
            return false;
        };
        if a.hwnd != hwnd || a.cursor.is_null() {
            return false;
        }
        let [left, top, right, bottom] = a.rect;
        let mut pos = POINT::default();
        // Convert the desktop pointer to the same physical client pixels as the mask.
        unsafe {
            if GetCursorPos(&mut pos) == 0
                || WindowFromPoint(pos) != hwnd
                || ScreenToClient(hwnd, &mut pos) == 0
                || !(left..right).contains(&pos.x)
                || !(top..bottom).contains(&pos.y)
            {
                return false;
            }
            SetCursor(a.cursor);
        }
        true
    })
}
unsafe extern "system" fn callback(
    hwnd: HWND,
    msg: u32,
    w: usize,
    l: isize,
    id: usize,
    _: usize,
) -> isize {
    if msg == WM_SETCURSOR && l as u16 == HTCLIENT as u16 && apply(hwnd) {
        return 1;
    }
    // Delegate all normal input and window lifecycle events to GPUI.
    unsafe {
        if msg == WM_NCDESTROY {
            RemoveWindowSubclass(hwnd, Some(callback), id);
            ARROW.with(|a| *a.borrow_mut() = Arrow::default());
        }
        let result = DefSubclassProc(hwnd, msg, w, l);
        if msg == WM_MOUSEMOVE {
            apply(hwnd);
        }
        result
    }
}
pub fn install(hwnd: HWND) {
    // Called on the window thread during bridge attachment.
    if unsafe { SetWindowSubclass(hwnd, Some(callback), 1, 0) } != 0 {
        ARROW.with(|a| a.borrow_mut().hwnd = hwnd);
    }
}
pub fn update(bounds: Bounds<Pixels>, scale: f32, ink: Option<u32>) {
    ARROW.with(|state| {
        let mut a = state.borrow_mut();
        if a.hwnd.is_null() {
            return;
        }
        let to_px = |v: Pixels| (f32::from(v) * scale).round() as i32;
        a.rect = [
            to_px(bounds.left()),
            to_px(bounds.top()),
            to_px(bounds.right()),
            to_px(bounds.bottom()),
        ];
        let n = (40. * scale).round().clamp(40., 320.) as i32;
        if a.ink != ink || n != a.size {
            let cursor = ink.map_or(null_mut(), |c| make_cursor(n, c));
            let old = std::mem::replace(&mut a.cursor, cursor);
            a.ink = ink;
            a.size = n;
            if !old.is_null() {
                // Never destroy a shared system cursor or leave the old one selected.
                unsafe {
                    if GetCursor() == old {
                        SetCursor(LoadCursorW(null_mut(), IDC_ARROW));
                    }
                    DestroyCursor(old);
                }
            }
        }
        let hwnd = a.hwnd;
        drop(a);
        if !hwnd.is_null() {
            apply(hwnd);
        }
    });
}

#[cfg(test)]
#[test]
fn native_cursor_hotspot_matches_tip_at_multiple_scales() {
    unsafe {
        for (size, x, y) in [(40, 7, 29), (50, 9, 36), (60, 11, 44), (80, 14, 58)] {
            let handle = make_cursor(size, 0xff296e);
            assert!(!handle.is_null());
            let mut info = ICONINFO::default();
            assert_ne!(GetIconInfo(handle, &mut info), 0);
            assert_eq!((info.fIcon, info.xHotspot, info.yHotspot), (0, x, y));
            DeleteObject(info.hbmColor);
            DeleteObject(info.hbmMask);
            DestroyCursor(handle);
        }
    }
}
