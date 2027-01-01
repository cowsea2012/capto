// One editor HWND per UI thread. The subclass stores no borrowed Rust pointers.
use gpui::{Bounds, Pixels};
use std::{cell::RefCell, ptr::null_mut};
use windows_sys::Win32::{
    Foundation::{HWND, POINT},
    Graphics::Gdi::{CreateBitmap, DeleteObject, ScreenToClient},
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
    let mut pixels = vec![0u32; (n * n) as usize];
    for y in 0..n {
        for x in 0..n {
            let u = (n - 1 - x) as f32 / n as f32;
            let v = y as f32 / n as f32;
            let shape = |outline: f32| {
                (u.max(v) <= 0.48 + outline && (u + v) <= 0.58 + outline)
                    || ((u - v).abs() <= 0.085 + outline && u + v <= 1.65 + outline)
            };
            pixels[(y * n + x) as usize] = if shape(0.) {
                0xff000000 | color
            } else if shape(0.055) {
                0xffffffff
            } else {
                0
            };
        }
    }
    // n is a multiple of 16. Both arrays cover every scan line. CreateIconIndirect
    // copies the bitmaps even though the cursor outlives the source buffers.
    let mask = vec![0u8; (n * n / 8) as usize];
    unsafe {
        let rgb = CreateBitmap(n, n, 1, 32, pixels.as_ptr().cast());
        let mono = CreateBitmap(n, n, 1, 1, mask.as_ptr().cast());
        let result = if rgb.is_null() || mono.is_null() {
            null_mut()
        } else {
            CreateIconIndirect(&ICONINFO {
                fIcon: 0,
                xHotspot: (n - 1) as u32,
                yHotspot: 0,
                hbmMask: mono,
                hbmColor: rgb,
            })
        };
        if !rgb.is_null() {
            DeleteObject(rgb);
        }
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
        let n = ((1.5 * scale).round() as i32).clamp(1, 8) * 16;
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
    });
}
