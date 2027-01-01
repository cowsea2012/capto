// A send-only command surface. Native callbacks queue owned bytes, never re-enter GPUI.
use anyhow::Result;
use async_channel::Sender;
use serde::Serialize;
use std::path::PathBuf;
#[derive(Serialize, serde::Deserialize)]
pub struct ImageExport {
    pub jpeg: bool,
    pub quality: f64,
    pub background: [f64; 3],
    pub path: Option<PathBuf>,
}
#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Command<'a> {
    pub action: &'a str,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub export: Option<ImageExport>,
    pub audio: bool,
    pub shadows: bool,
    pub hide_shortcuts: bool,
    pub directory: Option<PathBuf>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub drag_path: Option<PathBuf>,
    pub capture_key: &'a str,
    pub stop_key: &'a str,
}
pub struct Event(pub String, pub Vec<u8>);
pub use backend::Bridge;
#[cfg(target_os = "macos")]
#[path = "mac_text.rs"]
mod mac_text;
#[cfg(target_os = "macos")]
pub use mac_text::CanvasInput;

#[cfg(target_os = "macos")]
mod backend {
    use super::*;
    use std::{
        ffi::{CStr, c_char},
        sync::OnceLock,
    };
    pub(super) type Callback = extern "C" fn(*const c_char, *const u8, usize);
    type Dispatch = unsafe extern "C" fn(*const u8, usize);
    static EVENTS: OnceLock<Sender<Event>> = OnceLock::new();
    pub(super) extern "C" fn receive(name: *const c_char, data: *const u8, len: usize) {
        if name.is_null() || (len > 0 && data.is_null()) {
            return;
        }
        // Bridge.swift lends the key and Data for the duration of this call only.
        let key = unsafe { CStr::from_ptr(name) }
            .to_string_lossy()
            .into_owned();
        let data = if len == 0 {
            Vec::new()
        } else {
            unsafe { std::slice::from_raw_parts(data, len) }.to_vec()
        };
        if let Some(tx) = EVENTS.get() {
            let _ = tx.try_send(Event(key, data));
        }
    }
    pub type ArrowCursor = unsafe extern "C" fn(f64, f64, f64, f64, u32);
    pub struct Bridge(
        Dispatch,
        pub(crate) &'static libloading::Library,
        pub ArrowCursor,
    );
    impl Bridge {
        pub fn attach(_: &gpui::Window, tx: Sender<Event>) -> Result<Self> {
            let path = std::env::current_exe()?
                .parent()
                .unwrap()
                .join("../Frameworks/libCaptoLab.dylib");
            // The menu and AppKit delegate may outlive the editor. Keep the signed
            // library mapped for the entire process, including OS shutdown callbacks.
            unsafe {
                let lib = Box::leak(Box::new(libloading::Library::new(path)?));
                let install = lib.get::<unsafe extern "C" fn(Callback)>(b"lab_install")?;
                let dispatch = *lib.get::<Dispatch>(b"lab_command")?;
                anyhow::ensure!(EVENTS.set(tx).is_ok());
                install(receive);
                let cursor = *lib.get::<ArrowCursor>(b"lab_arrow_cursor")?;
                Ok(Self(dispatch, lib, cursor))
            }
        }
        pub fn send(&mut self, cmd: &Command<'_>) -> Result<()> {
            let bytes = serde_json::to_vec(cmd)?;
            // lab_command copies the buffer before scheduling its MainActor task.
            unsafe { (self.0)(bytes.as_ptr(), bytes.len()) };
            Ok(())
        }
    }
}

#[cfg(windows)]
mod backend {
    use super::*;
    use raw_window_handle::{HasWindowHandle, RawWindowHandle};
    use std::{
        io::{BufReader, Read, Write},
        os::windows::process::CommandExt,
        process::{ChildStdin, Stdio},
    };
    use windows_sys::Win32::UI::WindowsAndMessaging::{
        SW_RESTORE, SetWindowDisplayAffinity, ShowWindowAsync, WDA_EXCLUDEFROMCAPTURE, WDA_NONE,
    };
    pub struct Bridge {
        stdin: ChildStdin,
        editor: isize,
        excluded: bool,
    }
    fn packet(input: &mut impl Read) -> Result<Event> {
        let mut len = [0];
        input.read_exact(&mut len)?;
        anyhow::ensure!((1..=32).contains(&len[0]));
        let mut kind = vec![0; len[0] as usize];
        input.read_exact(&mut kind)?;
        let mut size = [0; 4];
        input.read_exact(&mut size)?;
        let n = u32::from_le_bytes(size) as usize;
        anyhow::ensure!(n <= 256 * 1024 * 1024);
        let mut data = vec![0; n];
        input.read_exact(&mut data)?;
        Ok(Event(String::from_utf8(kind)?, data))
    }
    impl Bridge {
        pub fn attach(window: &gpui::Window, tx: Sender<Event>) -> Result<Self> {
            let RawWindowHandle::Win32(hwnd) = HasWindowHandle::window_handle(window)
                .map_err(|_| anyhow::anyhow!("Missing window handle"))?
                .as_raw()
            else {
                anyhow::bail!("Missing HWND")
            };
            let path = std::env::current_exe()?
                .parent()
                .unwrap()
                .join(if crate::INSTALLED {
                    "Capto.exe"
                } else {
                    "native/CaptoLab.Native.exe"
                });
            crate::win_cursor::install(hwnd.hwnd.get() as _);
            let mut child = std::process::Command::new(path)
                .args(crate::INSTALLED.then_some("--bridge"))
                .arg(hwnd.hwnd.get().to_string())
                .arg(std::process::id().to_string())
                .creation_flags(0x08000000)
                .stdin(Stdio::piped())
                .stdout(Stdio::piped())
                .spawn()?;
            let stdin = child.stdin.take().unwrap();
            let mut input = BufReader::new(child.stdout.take().unwrap());
            std::thread::spawn(move || {
                while let Ok(event) = packet(&mut input) {
                    if tx.send_blocking(event).is_err() {
                        break;
                    }
                }
                let _ = tx.try_send(Event("offline".into(), vec![]));
                let _ = child.wait();
            });
            Ok(Self {
                stdin,
                editor: hwnd.hwnd.get(),
                excluded: false,
            })
        }
        pub fn send(&mut self, cmd: &Command<'_>) -> Result<()> {
            let mut line = if cmd.action == "record" {
                let mut message = serde_json::to_value(cmd)?;
                // Only the process that owns the top-level HWND can set capture affinity.
                self.excluded = unsafe {
                    SetWindowDisplayAffinity(self.editor as _, WDA_EXCLUDEFROMCAPTURE) != 0
                };
                message["editorExcluded"] = self.excluded.into();
                serde_json::to_vec(&message)?
            } else {
                serde_json::to_vec(cmd)?
            };
            line.push(b'\n');
            if let Err(error) = self.stdin.write_all(&line) {
                if cmd.action == "record" {
                    self.end_capture(false);
                }
                return Err(error.into());
            }
            Ok(())
        }
        pub fn end_capture(&mut self, offline: bool) {
            unsafe {
                if self.excluded {
                    SetWindowDisplayAffinity(self.editor as _, WDA_NONE);
                    self.excluded = false;
                }
                // A crashed bridge cannot unhide the editor on our behalf.
                if offline {
                    ShowWindowAsync(self.editor as _, SW_RESTORE);
                }
            }
        }
    }
}
