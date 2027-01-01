// All AppKit calls run on GPUI's foreground thread. NativeView retains the
// NSScrollView. Keep the pointer private and only access it while the handle lives.
use super::backend::{Callback, receive};
use gpui::{App, NativeView, Window};
use std::{
    ffi::{CString, c_char, c_void},
    ptr::NonNull,
};
type Create = unsafe extern "C" fn(*const u8, usize, *const c_char, f64, Callback) -> *mut c_void;
type Release = unsafe extern "C" fn(*mut c_void);
type Receiver = extern "C" fn(*mut c_void, *const u8, usize);
type Read = unsafe extern "C" fn(*mut c_void, bool, *mut c_void, Receiver) -> bool;
type Height = unsafe extern "C" fn(*mut c_void, f64) -> f64;

pub struct CanvasInput {
    pub view: NativeView,
    pub token: String,
    pointer: NonNull<c_void>,
    read: Read,
    height: Height,
}
impl CanvasInput {
    pub fn new(
        lib: &libloading::Library,
        value: &str,
        font: f64,
        w: &mut Window,
        cx: &mut App,
    ) -> anyhow::Result<Self> {
        let token = uuid::Uuid::new_v4().to_string();
        let id = CString::new(token.as_str())?;
        // SAFETY: CanvasText.swift exports these signatures. The bridge is
        // mapped for the process lifetime. Balance create even on attach failure.
        unsafe {
            let create = lib.get::<Create>(b"lab_text_create")?;
            let release = lib.get::<Release>(b"lab_text_release")?;
            let read = *lib.get::<Read>(b"lab_text_read")?;
            let height = *lib.get::<Height>(b"lab_text_height")?;
            let pointer = NonNull::new(create(
                value.as_ptr(),
                value.len(),
                id.as_ptr(),
                font,
                receive,
            ))
            .ok_or_else(|| anyhow::anyhow!("NSTextView unavailable"))?;
            let attached = NativeView::new(pointer, w, cx);
            release(pointer.as_ptr());
            let view = attached?;
            view.set_background(gpui::white(), cx);
            Ok(Self {
                view,
                token,
                pointer,
                read,
                height,
            })
        }
    }
    pub fn height(&self, width: f32) -> f32 {
        unsafe { (self.height)(self.pointer.as_ptr(), width.into()) as f32 }
    }
    pub fn snapshot(&self, finish: bool) -> Option<String> {
        extern "C" fn copy(out: *mut c_void, data: *const u8, len: usize) {
            if len == 0 {
                return;
            }
            // The Swift side borrows the UTF-8 bytes synchronously.
            unsafe {
                *out.cast::<String>() =
                    String::from_utf8_lossy(std::slice::from_raw_parts(data, len)).into_owned()
            }
        }
        let mut value = String::new();
        let ok =
            unsafe { (self.read)(self.pointer.as_ptr(), finish, (&raw mut value).cast(), copy) };
        ok.then_some(value)
    }
}
