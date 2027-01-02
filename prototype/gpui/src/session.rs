// Platform-independent capture policy. Only editor captures can replace a page.
use super::*;
use native::{Bridge, Command, Event};
use serde::{Deserialize, Serialize};
use std::time::Instant;

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum NativeAction {
    Buttons(u8),
    Language(bool),
    ReduceMotion,
    Section(settings::Section),
    Editor,
    Website,
    Repository,
    CheckUpdate,
    #[cfg(target_os = "macos")]
    MacOptions,
    #[cfg(target_os = "macos")]
    ToolOptions,
    Shot(&'static str, bool),
    Record,
    Stop,
    Audio,
    #[cfg(target_os = "macos")]
    Shadow,
    Folder,
    ResetFolder,
    ExportFolder,
    ResetExport,
    Bind(usize),
    #[cfg(windows)]
    BindTool(Tool),
    Settings,
    #[cfg(target_os = "macos")]
    MenuBar,
    ShortcutHints,
    Privacy,
    Reveal,
    Hide,
}
#[derive(Default, Clone, Copy, PartialEq, Debug)]
pub enum State {
    #[default]
    Idle,
    Shot {
        clipboard: bool,
    },
    Selecting,
    #[cfg(windows)]
    Starting,
    Recording(Instant),
    Saving,
}
impl State {
    fn can_start_recording(self) -> bool {
        #[cfg(windows)]
        if self == Self::Starting {
            return true;
        }
        self == Self::Selecting
    }
    pub fn can_stop(self) -> bool {
        self.start(NativeAction::Stop).is_some()
    }
    pub fn start(self, action: NativeAction) -> Option<Self> {
        match (self, action) {
            (Self::Idle, NativeAction::Shot(_, clipboard)) => Some(Self::Shot { clipboard }),
            (Self::Idle, NativeAction::Record) => Some(Self::Selecting),
            #[cfg(windows)]
            (Self::Starting, NativeAction::Stop) => Some(Self::Saving),
            (Self::Recording(_), NativeAction::Stop) => Some(Self::Saving),
            _ => None,
        }
    }
}
#[derive(Default, Clone, Serialize, Deserialize)]
pub struct Preferences {
    #[serde(default)]
    pub chinese: bool,
    #[serde(default)]
    pub button_size: u8,
    #[serde(default)]
    pub reduce_motion: Option<bool>,
    pub keys: [String; 2],
    pub folder: Option<PathBuf>,
    #[serde(default)]
    pub export_folder: Option<PathBuf>,
    pub no_shadow: bool,
    #[serde(default)]
    pub hide_shortcuts: bool,
    #[cfg(target_os = "macos")]
    #[serde(default)]
    pub show_menu_bar: bool,
    #[cfg_attr(target_os = "macos", serde(skip))]
    #[serde(default)]
    pub tool_keys: Vec<(Tool, String)>,
}
impl Preferences {
    #[cfg(windows)]
    fn global_key(s: &str, m: gpui::Modifiers) -> Option<String> {
        if s.len() != 1 || !s.as_bytes()[0].is_ascii_alphanumeric() || m.platform {
            return None;
        }
        if !m.alt && !m.control && !m.shift && s.as_bytes()[0].is_ascii_alphabetic() {
            return Some(s.to_ascii_uppercase());
        }
        if [m.control, m.alt, m.shift]
            .into_iter()
            .filter(|v| *v)
            .count()
            < 2
        {
            return None;
        }
        let key = shortcuts::tool_label(s, m.control, m);
        Some(
            key.strip_prefix("Ctrl+Alt+Shift+")
                .filter(|v| v.as_bytes()[0].is_ascii_alphabetic())
                .unwrap_or(&key)
                .to_owned(),
        )
    }
    fn key_valid(s: &str) -> bool {
        #[cfg(windows)]
        if let Some((prefix, k)) = s.rsplit_once('+') {
            return matches!(
                prefix,
                "Ctrl+Shift" | "Ctrl+Alt" | "Alt+Shift" | "Ctrl+Alt+Shift"
            ) && k.len() == 1
                && (k.as_bytes()[0].is_ascii_digit()
                    || (prefix != "Ctrl+Alt+Shift" && k.as_bytes()[0].is_ascii_uppercase()));
        }
        s.is_empty() || (s.len() == 1 && s.as_bytes()[0].is_ascii_uppercase())
    }
    fn destination(&self, action: &str) -> Option<PathBuf> {
        let folder = match action {
            "record" => &self.folder,
            "export" => &self.export_folder,
            _ => return None,
        };
        folder.clone().or_else(dirs::download_dir)
    }
    fn valid(&self) -> bool {
        self.keys.iter().all(|k| Self::key_valid(k))
            && (self.keys[0].is_empty() || self.keys[0] != self.keys[1])
            && self.export_folder.as_ref().is_none_or(|d| d.is_absolute())
            && self.folder.as_ref().is_none_or(|d| d.is_absolute())
    }
    fn path() -> Option<PathBuf> {
        Some(store::root().ok()?.parent()?.join("capture.json"))
    }
    pub(super) fn load() -> Self {
        Self::path()
            .and_then(|p| std::fs::read(p).ok())
            .and_then(|b| serde_json::from_slice(&b).ok())
            .filter(Self::valid)
            .unwrap_or_default()
    }
    fn save(&self) -> anyhow::Result<()> {
        let file =
            Self::path().ok_or_else(|| anyhow::anyhow!("Missing configuration directory"))?;
        std::fs::create_dir_all(file.parent().unwrap())?;
        store::atomic(&file, &serde_json::to_vec_pretty(self)?)
    }
}
#[derive(Default)]
pub struct Session {
    pub(super) bridge: Option<Bridge>,
    pub ready: bool,
    pub version: String,
    installing: bool,
    pub state: State,
    pub prefs: Preferences,
    pub audio: bool,
    pub settings: Option<settings::Section>,
    pub settings_serial: usize,
    pub binding: Option<usize>,
    #[cfg(windows)]
    pub binding_tool: Option<Tool>,
    pending: Option<[String; 2]>,
    pub saved: Option<PathBuf>,
    pub denied: bool,
    #[cfg(windows)]
    pub drag_start: Option<Point<Pixels>>,
}
impl Session {
    pub(super) fn with_preferences(prefs: Preferences) -> Self {
        Self {
            prefs,
            ..Default::default()
        }
    }

    pub(super) fn send(&mut self, action: &str) -> bool {
        self.send_export(action, None)
    }
    pub(super) fn send_export(
        &mut self,
        action: &str,
        export: Option<native::ImageExport>,
    ) -> bool {
        let keys = self.pending.as_ref().unwrap_or(&self.prefs.keys);
        let cmd = Command {
            chinese: crate::chinese(),
            action,
            export,
            audio: self.audio,
            shadows: !self.prefs.no_shadow,
            drag_path: None,
            directory: self.prefs.destination(action),
            capture_key: &keys[0],
            stop_key: &keys[1],
            hide_shortcuts: self.prefs.hide_shortcuts,
            #[cfg(target_os = "macos")]
            show_menu_bar: self.prefs.show_menu_bar,
        };
        self.bridge.as_mut().is_some_and(|b| b.send(&cmd).is_ok())
    }
    pub fn running(&self) -> bool {
        self.state != State::Idle
    }
}
impl Lab {
    pub fn attach(&mut self, w: &mut Window, cx: &mut Context<Self>) {
        let (tx, rx) = async_channel::unbounded();
        match Bridge::attach(w, tx) {
            Ok(bridge) => self.session.bridge = Some(bridge),
            Err(e) => {
                eprintln!("Native bridge: {e}");
                self.note(tr!("session.bridge_failed"));
                cx.notify();
                return;
            }
        }
        self.session.send("language");
        cx.spawn_in(w, async move |this, cx| {
            while let Ok(event) = rx.recv().await {
                if this
                    .update_in(cx, |lab, w, cx| lab.native_event(event, w, cx))
                    .is_err()
                {
                    break;
                }
            }
        })
        .detach()
    }
    #[cfg(windows)]
    pub fn begin_file_drag(&mut self, cx: &mut Context<Self>) {
        let Some(path) = self.prepare_drag(cx) else {
            return;
        };
        let command = Command {
            chinese: crate::chinese(),
            action: "drag",
            export: None,
            drag_path: Some(path),
            audio: false,
            shadows: false,
            directory: None,
            capture_key: "",
            stop_key: "",
            hide_shortcuts: false,
            #[cfg(target_os = "macos")]
            show_menu_bar: false,
        };
        if !self
            .session
            .bridge
            .as_mut()
            .is_some_and(|bridge| bridge.send(&command).is_ok())
        {
            self.note(tr!("session.drag_offline"));
            cx.notify()
        }
    }
    pub fn prepare_drag(&mut self, cx: &mut Context<Self>) -> Option<PathBuf> {
        let dir = tempfile::tempdir().ok()?;
        let path = dir.path().join(format!("{}.png", crate::APP_NAME));
        if store::export(&mut self.page, &path, false).is_err() {
            self.note(tr!("session.drag_failed"));
            cx.notify();
            return None;
        }
        self.drag_file = Some(dir);
        Some(path)
    }
    fn register(&mut self, keys: [String; 2]) {
        if self.session.pending.is_some() {
            return;
        }
        let mut next = self.session.prefs.clone();
        next.keys = keys;
        if !next.valid() {
            self.note(tr!("session.duplicate_keys"));
            return;
        }
        self.session.pending = Some(next.keys);
        if !self.session.send("keys") {
            self.session.pending = None;
            self.note(tr!("session.keys_unchanged"))
        }
    }
    pub fn bind_key(
        &mut self,
        key: &str,
        _modifiers: gpui::Modifiers,
        cx: &mut Context<Self>,
    ) -> bool {
        #[cfg(windows)]
        if let Some(tool) = self.session.binding_tool.take() {
            cx.notify();
            let label = match key {
                "escape" => {
                    self.note(tr!("main.cancelled"));
                    return true;
                }
                "backspace" | "delete" => None,
                s if s.len() == 1 && s.as_bytes()[0].is_ascii_alphabetic() => {
                    if _modifiers.platform
                        || (_modifiers.control
                            && (_modifiers.alt
                                || shortcuts::command(s, true, _modifiers.shift).is_some()
                                || s == "q"))
                    {
                        self.session.binding_tool = Some(tool);
                        self.note(tr!("session.reserved"));
                        return true;
                    }
                    Some(shortcuts::tool_label(s, _modifiers.control, _modifiers))
                }
                _ => {
                    self.session.binding_tool = Some(tool);
                    self.note(tr!("session.invalid_binding"));
                    return true;
                }
            };
            let keys = &mut self.session.prefs.tool_keys;
            if keys
                .iter()
                .any(|(t, k)| *t != tool && Some(k) == label.as_ref())
            {
                self.note(tr!("session.duplicate_keys"));
                return true;
            }
            keys.retain(|(t, _)| *t != tool);
            if let Some(k) = label {
                keys.push((tool, k));
            }
            self.note(tr!("session.tool_updated"));
            self.persist_settings();
            return true;
        }
        let Some(index) = self.session.binding else {
            return false;
        };
        cx.notify();
        let mut keys = self.session.prefs.keys.clone();
        match key {
            "escape" => self.note(tr!("main.cancelled")),
            "backspace" | "delete" => {
                keys[index].clear();
                self.register(keys)
            }
            #[cfg(windows)]
            s => {
                let Some(label) = Preferences::global_key(s, _modifiers) else {
                    self.note(tr!("session.global_help"));
                    return true;
                };
                keys[index] = label;
                self.register(keys)
            }
            #[cfg(target_os = "macos")]
            s if s.len() == 1 && s.as_bytes()[0].is_ascii_alphabetic() => {
                keys[index] = s.to_ascii_uppercase();
                self.register(keys)
            }
            #[cfg(target_os = "macos")]
            _ => {
                self.note(tr!("session.invalid_binding"));
                return true;
            }
        }
        self.session.binding = None;
        true
    }
    fn persist_settings(&mut self) {
        if self.session.prefs.save().is_err() {
            self.note(tr!("session.temporary_settings"))
        }
    }
    pub fn capture_action(&mut self, action: NativeAction, w: &mut Window, cx: &mut Context<Self>) {
        use NativeAction::*;
        cx.notify();
        self.session.binding = None;
        #[cfg(windows)]
        {
            self.session.binding_tool = None;
        }
        if action == Reveal {
            if let Some(path) = &self.session.saved {
                cx.reveal_path(path)
            }
            return;
        }
        if self.busy || self.drag.is_some() || !self.history.is_empty() {
            return;
        }
        if self.session.running() && action != Stop {
            self.note(tr!("session.finish_capture"));
            return;
        }
        match action {
            Settings | Section(_) => {
                let page = if let Section(section) = action {
                    section
                } else {
                    settings::Section::General
                };
                if self.session.settings.is_none() {
                    if !self.finish(true, w, cx) {
                        return;
                    }
                    self.space = false;
                    #[cfg(target_os = "macos")]
                    if let Some(bridge) = &self.session.bridge {
                        // Remove the native drawing cursor while the canvas is offscreen.
                        unsafe {
                            (bridge.2)(0., 0., 0., 0., 0);
                        }
                    }
                    #[cfg(windows)]
                    crate::win_cursor::update(Default::default(), w.scale_factor(), None);
                }
                self.session.settings = Some(page);
                self.session.settings_serial = self.serial;
                self.focus.focus(w, cx);
                return;
            }
            Editor => {
                self.session.settings = None;
                self.focus.focus(w, cx);
                return;
            }
            Website => {
                cx.open_url("https://capto.kenlao.net/");
                return;
            }
            Repository => {
                cx.open_url("https://github.com/cowsea2012/capto");
                return;
            }
            Language(zh) => {
                self.session.prefs.chinese = zh;
                set_chinese(zh);
                self.session.send("language");
                self.note(tr!("view.language_changed"));
            }
            Buttons(size) => {
                self.session.prefs.button_size = size.min(2);
                self.note(tr!("view.buttons_changed"));
            }
            ReduceMotion => {
                let reduce = !cx.reduce_motion();
                self.session.prefs.reduce_motion = Some(reduce);
                cx.set_reduce_motion(reduce);
                self.note(if reduce {
                    tr!("main.reduced_motion")
                } else {
                    tr!("main.motion_enabled")
                });
            }
            _ => {}
        }
        if matches!(action, Language(_) | Buttons(_) | ReduceMotion) {
            self.persist_settings();
            return;
        }
        if !self.session.ready {
            self.note(tr!("session.unavailable"));
            return;
        }
        if action == Privacy {
            self.session.send("privacy");
            return;
        }
        match action {
            #[cfg(target_os = "macos")]
            MenuBar => {
                self.session.prefs.show_menu_bar = !self.session.prefs.show_menu_bar;
                self.session.send("hints");
                self.persist_settings();
            }
            ShortcutHints => {
                self.session.prefs.hide_shortcuts = !self.session.prefs.hide_shortcuts;
                #[cfg(target_os = "macos")]
                self.session.send("hints");
                self.note(if self.session.prefs.hide_shortcuts {
                    tr!("session.hints_hidden")
                } else {
                    tr!("session.hints_visible")
                });
                self.persist_settings();
            }
            CheckUpdate => {
                self.session.send("updates");
            }
            #[cfg(target_os = "macos")]
            MacOptions => {
                self.session.send("macOptions");
            }
            #[cfg(target_os = "macos")]
            ToolOptions => {
                self.session.send("toolOptions");
            }
            #[cfg(windows)]
            BindTool(tool) => {
                self.focus.focus(w, cx);
                self.session.binding_tool = Some(tool);
                self.note(tr!("session.bind_help"));
            }
            Bind(index) => {
                if self.session.pending.is_none() {
                    self.focus.focus(w, cx);
                    self.session.binding = Some(index);
                    self.note(if cfg!(windows) {
                        tr!("session.global_help")
                    } else {
                        tr!("session.bind_help")
                    })
                }
            }
            Audio => {
                self.session.audio = !self.session.audio;
                self.note(if self.session.audio {
                    tr!("session.system_audio")
                } else {
                    tr!("session.muted")
                })
            }
            #[cfg(target_os = "macos")]
            Shadow => {
                self.session.prefs.no_shadow = !self.session.prefs.no_shadow;
                self.note(tr!("session.shadow_changed"));
                self.persist_settings()
            }
            ResetExport => {
                self.session.prefs.export_folder = None;
                self.note(tr!("session.export_reset"));
                self.persist_settings()
            }
            ResetFolder => {
                self.session.prefs.folder = None;
                self.note(tr!("session.default_folder"));
                self.persist_settings()
            }
            Folder | ExportFolder => {
                let exporting = action == ExportFolder;
                self.busy = true;
                let rx = cx.prompt_for_paths(PathPromptOptions {
                    files: false,
                    directories: true,
                    multiple: false,
                    prompt: Some(
                        if exporting {
                            tr!("session.choose_export")
                        } else {
                            tr!("session.choose_folder")
                        }
                        .into(),
                    ),
                });
                cx.spawn(async move |this, cx| {
                    let result = rx.await;
                    let _ = this.update(cx, |lab, cx| {
                        lab.busy = false;
                        match result {
                            Ok(Ok(Some(paths))) if paths.len() == 1 && paths[0].is_dir() => {
                                if exporting {
                                    lab.session.prefs.export_folder = Some(paths[0].clone());
                                    lab.note(tr!("session.export_changed"));
                                } else {
                                    lab.session.prefs.folder = Some(paths[0].clone());
                                    lab.note(tr!("session.folder_changed"));
                                }
                                lab.persist_settings()
                            }
                            Ok(Ok(None)) => {}
                            _ => lab.note(tr!("session.folder_failed")),
                        }
                        cx.notify();
                    });
                })
                .detach()
            }
            Hide => {
                self.session.send("hide");
            }
            Shot(..) | Record | Stop => {
                let Some(next) = self.session.state.start(action) else {
                    return;
                };
                if matches!(action, Shot(_, false)) {
                    if !self.finish(true, w, cx) || (!self.pristine && !self.checkpoint(None)) {
                        return;
                    }
                    self.size_input = None;
                }
                let (name, status) = match action {
                    Shot(mode, _) => (
                        mode,
                        if self.session.prefs.hide_shortcuts {
                            tr!("session.preparing")
                        } else {
                            tr!("session.preparing_keys")
                        },
                    ),
                    Record => (
                        "record",
                        if self.session.prefs.hide_shortcuts {
                            tr!("session.select_region")
                        } else {
                            tr!("session.select_region_keys")
                        },
                    ),
                    _ => ("stop", tr!("session.finalizing")),
                };
                if self.session.send(name) {
                    self.session.settings = None;
                    self.session.state = next;
                    self.note(status)
                } else {
                    self.note(tr!("session.unresponsive"))
                }
            }
            _ => {}
        }
    }
    fn recording_timer(&mut self, cx: &mut Context<Self>) {
        let start = Instant::now();
        self.session.state = State::Recording(start);
        self.session.denied = false;
        self.note(tr!("session.recording"));
        cx.spawn(async move |this, cx| {
            loop {
                cx.background_executor().timer(Duration::from_secs(1)).await;
                if !this
                    .update(cx, |s, cx| {
                        if s.session.state != State::Recording(start) {
                            return false;
                        }
                        cx.notify();
                        true
                    })
                    .unwrap_or(false)
                {
                    break;
                }
            }
        })
        .detach();
    }
    fn native_event(&mut self, Event(kind, data): Event, w: &mut Window, cx: &mut Context<Self>) {
        use NativeAction::*;
        #[cfg(windows)]
        if kind == "offline"
            && let Some(bridge) = self.session.bridge.as_ref()
        {
            bridge.restore_editor();
        }
        let value = || String::from_utf8_lossy(&data);
        cx.notify();
        match kind.as_str() {
            #[cfg(target_os = "macos")]
            "textChanged" | "textCommit" | "textCancel" => {
                if self
                    .edit
                    .as_ref()
                    .is_some_and(|edit| edit.input.token == value())
                {
                    match kind.as_str() {
                        "textChanged" => self.text_changed(cx),
                        "textCommit" => self.run(Cmd::Commit, w, cx),
                        _ => self.run(Cmd::Cancel, w, cx),
                    }
                }
            }
            #[cfg(target_os = "macos")]
            "toolKeys" => {
                if let Ok(keys) =
                    serde_json::from_slice::<std::collections::BTreeMap<String, String>>(&data)
                {
                    self.session.prefs.tool_keys = keys
                        .into_iter()
                        .filter_map(|(key, label)| {
                            let tool: Tool = serde_json::from_value(key.into()).ok()?;
                            (tool != Stamp).then_some((tool, label))
                        })
                        .collect();
                }
            }
            "tool" => {
                if let Ok(tool) = serde_json::from_value::<Tool>(value().into_owned().into())
                    && tool != Stamp
                {
                    self.run(Cmd::Pick(tool), w, cx)
                }
            }
            "legacyBrush" if !self.has_style => {
                if let Ok(brush) = serde_json::from_slice::<Brush>(&data)
                    && brush.valid()
                {
                    self.brush = brush
                }
            }
            "legacyColors" if !self.has_style => {
                if let Ok(colors) = serde_json::from_slice::<Vec<Ink>>(&data) {
                    for c in colors.into_iter().filter(|c| c.valid()).take(10) {
                        let [r, g, b, _] = c.bytes();
                        let value = u32::from_be_bytes([0, r, g, b]);
                        if !self.colors.contains(&value) {
                            self.colors.push(value)
                        }
                    }
                }
            }
            "prepareUpdate" if crate::INSTALLED => {
                if self.drag.is_some()
                    || !self.close(w, cx)
                    || !(self.pristine || self.checkpoint(None))
                {
                    self.note(tr!("session.defer_update"));
                } else if self.session.send("installUpdate") {
                    self.session.installing = true;
                    self.busy = true;
                    self.note(tr!("session.installing"));
                } else {
                    self.note(tr!("session.update_failed"));
                }
            }
            "updateAborted" if self.session.installing => {
                self.session.installing = false;
                self.busy = false;
                self.note(tr!("session.update_aborted"));
            }
            "updateExit" if self.session.installing => cx.quit(),
            "version" => self.session.version = value().into_owned(),
            "ready" => {
                self.session.ready = true;
                #[cfg(target_os = "macos")]
                self.session.send("hints");
                self.session.denied = value() == "needsPermission";
                let keys = std::mem::take(&mut self.session.prefs.keys);
                if keys.iter().any(|k| !k.is_empty()) {
                    self.register(keys)
                }
            }
            "keys" => {
                if let Some(keys) = self.session.pending.take() {
                    self.session.prefs.keys = keys;
                    self.note(tr!("session.keys_updated"));
                    self.persist_settings()
                }
            }
            "hidden" => self.note(tr!("session.hidden")),
            "dragged" => self.note(tr!("session.dragged")),
            "dragCancel" => self.note(tr!("session.drag_cancelled")),
            "conflict" => {
                self.session.pending = None;
                self.note(tr!("session.conflict"))
            }
            "hotkey" => {
                let key = value();
                if key.is_empty() {
                    return;
                }
                let keys = &self.session.prefs.keys;
                if key == keys[0] {
                    self.capture_action(Shot("region", true), w, cx)
                } else if key == keys[1] {
                    self.capture_action(Stop, w, cx)
                }
            }
            "exportReady" | "exportCancel" | "exportFailed" if self.busy => {
                self.busy = false;
                match kind.as_str() {
                    "exportCancel" => (),
                    "exportReady" => {
                        match store::finish_export(&mut self.page, &data, self.export_jpeg) {
                            Ok(name) => self.note(format!("{} {name}", tr!("main.exported"))),
                            Err(_) => self.note(tr!("main.write_failed")),
                        }
                    }
                    _ => self.note(tr!("main.dialog_failed")),
                }
            }
            "request" => match value().as_ref() {
                "about" => self.capture_action(Section(settings::Section::About), w, cx),
                "captureSettings" => self.capture_action(Section(settings::Section::Files), w, cx),
                "export" => self.run(Cmd::ExportCurrent, w, cx),
                "copyResult" => self.run(Cmd::Copy, w, cx),
                "pasteBase" => self.run(Cmd::PasteImage, w, cx),
                "duplicateObject" => self.run(Cmd::Duplicate, w, cx),
                "deleteObject" => self.run(Cmd::Delete, w, cx),
                "frontObject" => self.run(Cmd::Layer(true), w, cx),
                "backObject" => self.run(Cmd::Layer(false), w, cx),
                "undo" => self.run(Cmd::Undo, w, cx),
                "redo" => self.run(Cmd::Redo, w, cx),
                "privacy" => self.capture_action(Privacy, w, cx),
                "applyCrop" if self.crop.is_some() => self.run(Cmd::Commit, w, cx),
                "resizeImage" => self.run(Cmd::Size, w, cx),
                "rotateRight" => self.run(Cmd::Rotate(1), w, cx),
                "rotateLeft" => self.run(Cmd::Rotate(3), w, cx),
                "rotateHalf" => self.run(Cmd::Rotate(2), w, cx),
                "open" => self.run(Cmd::Open, w, cx),
                "save" => self.run(Cmd::Save, w, cx),
                "history" => self.run(Cmd::History, w, cx),
                "recovery" => {
                    if let Some(root) = &self.root {
                        cx.reveal_path(root)
                    }
                }
                "plus" => self.run(Cmd::Plus, w, cx),
                "minus" => self.run(Cmd::Minus, w, cx),
                "fit" => self.run(Cmd::Fit, w, cx),
                "actual" => self.run(Cmd::Actual, w, cx),
                "regionEditor" => self.capture_action(Shot("region", false), w, cx),
                "displayEditor" => self.capture_action(Shot("display", false), w, cx),
                "windowEditor" => self.capture_action(Shot("window", false), w, cx),
                "settings" => self.capture_action(Settings, w, cx),
                "show" => {
                    self.session.send("show");
                    w.activate_window();
                    cx.activate(true)
                }
                "quit" => {
                    if self.close(w, cx) {
                        cx.quit()
                    } else {
                        self.session.send("show");
                    }
                }
                "region" => self.capture_action(Shot("region", true), w, cx),
                "display" => self.capture_action(Shot("display", true), w, cx),
                "window" => self.capture_action(Shot("window", true), w, cx),
                "reveal" => self.capture_action(Reveal, w, cx),
                "record" => self.capture_action(Record, w, cx),
                "stop" => self.capture_action(Stop, w, cx),
                _ => {}
            },
            "png" => {
                let State::Shot { clipboard } = self.session.state else {
                    return;
                };
                self.session.state = State::Idle;
                self.session.denied = false;
                if clipboard {
                    #[cfg(windows)]
                    if win_clipboard::write(w, &data, None).is_err() {
                        self.note(tr!("main.clipboard_failed"));
                        self.session.send("show");
                        return;
                    }
                    #[cfg(target_os = "macos")]
                    cx.write_to_clipboard(ClipboardItem::new_image(&Image::from_bytes(
                        ImageFormat::Png,
                        data,
                    )));
                    self.session.send("sound");
                    self.note(tr!("session.clipboard"))
                } else if let Ok(mut page) = Page::decode(&data) {
                    page.doc.name = tr!("session.document_name").into();
                    self.switch(page, w, cx)
                } else {
                    self.note(tr!("session.invalid_capture"))
                }
            }
            #[cfg(windows)]
            "starting" if self.session.state == State::Selecting => {
                self.session.state = State::Starting;
                self.note(tr!("session.preparing"));
            }
            #[cfg(windows)]
            "stopping" if self.session.running() => {
                self.session.state = State::Saving;
                self.note(tr!("session.finalizing"));
            }
            #[cfg(windows)]
            "stopFailed" => {
                self.recording_timer(cx);
                self.note(tr!("session.stop_first"));
                let _alert = w.prompt(
                    PromptLevel::Warning,
                    tr!("session.error_title"),
                    Some(&value()),
                    &[tr!("session.ok")],
                    cx,
                );
            }
            "started" if self.session.state.can_start_recording() => {
                self.recording_timer(cx);
            }
            "saved" => {
                self.session.state = State::Idle;
                let path = PathBuf::from(value().as_ref());
                if path.is_file() {
                    self.session.saved = Some(path);
                    self.note(tr!("session.movie_saved"))
                } else {
                    self.note(tr!("session.movie_missing"))
                }
            }
            "cancel" => {
                self.session.state = State::Idle;
                self.note(tr!("session.cancelled_kept"))
            }
            "blocked" => self.note(tr!("session.stop_first")),
            "error" | "denied" => {
                self.session.state = State::Idle;
                self.session.send("show");
                if kind == "denied" {
                    self.session.denied = true;
                    self.note(tr_format!("session.allow_capture", crate::APP_NAME));
                } else {
                    self.note(tr!("session.failed_kept"));
                    let _alert = w.prompt(
                        PromptLevel::Warning,
                        tr!("session.error_title"),
                        Some(&value()),
                        &[tr!("session.ok")],
                        cx,
                    );
                }
            }
            "offline" => {
                self.session = Session::default();
                w.activate_window();
                cx.activate(true);
                self.note(tr!("session.offline"))
            }
            _ => {}
        }
    }
}

#[cfg(test)]
mod tests {
    use super::{Command, Instant, NativeAction, Preferences, State};
    #[test]
    fn no_reentry_or_restart_while_finalizing() {
        let start = State::Idle.start(NativeAction::Record).unwrap();
        assert_eq!(start, State::Selecting);
        let recording = State::Recording(Instant::now());
        let stop = recording.start(NativeAction::Stop).unwrap();
        assert_eq!(stop, State::Saving);
        for state in [start, recording, stop, State::Shot { clipboard: true }] {
            assert!(state.start(NativeAction::Record).is_none());
            assert!(state.start(NativeAction::Shot("region", false)).is_none());
        }
        assert!(stop.start(NativeAction::Stop).is_none());
        assert_ne!(
            State::Idle.start(NativeAction::Shot("display", true)),
            State::Idle.start(NativeAction::Shot("display", false))
        );
    }
    #[cfg(windows)]
    #[test]
    fn stop_before_first_frame_cannot_restart_timer() {
        assert!(State::Starting.can_stop());
        let saving = State::Starting.start(NativeAction::Stop).unwrap();
        assert!(!saving.can_start_recording() && !saving.can_stop());
    }
    #[cfg(windows)]
    #[test]
    fn global_shortcuts_keep_legacy_keys_and_distinguish_modifiers() {
        let m = gpui::Modifiers {
            control: true,
            shift: true,
            ..Default::default()
        };
        assert_eq!(
            Preferences::global_key("s", m).as_deref(),
            Some("Ctrl+Shift+S")
        );
        assert_eq!(
            Preferences::global_key("s", gpui::Modifiers { alt: true, ..m }).as_deref(),
            Some("S")
        );
        assert!(
            Preferences::global_key(
                "c",
                gpui::Modifiers {
                    control: true,
                    ..Default::default()
                }
            )
            .is_none()
        );
        assert!(Preferences::key_valid("Ctrl+Alt+3"));
        assert!(!Preferences::key_valid("Ctrl+C"));
        assert!(!Preferences::key_valid("Ctrl+Shift+F12"));
    }
    #[test]
    fn legacy_preferences_default_to_small_english_controls() {
        let mut prefs: Preferences =
            serde_json::from_str(r#"{"keys":["A","B"],"no_shadow":true,"hide_shortcuts":true}"#)
                .unwrap();
        assert!(!prefs.chinese && prefs.button_size == 0);
        #[cfg(target_os = "macos")]
        {
            assert!(!prefs.show_menu_bar && !Preferences::default().show_menu_bar);
            prefs.show_menu_bar = true;
        }
        prefs.chinese = true;
        assert_eq!(prefs.reduce_motion, None);
        prefs.button_size = 2;
        prefs.reduce_motion = Some(true);
        let loaded: Preferences =
            serde_json::from_slice(&serde_json::to_vec(&prefs).unwrap()).unwrap();
        assert!(
            loaded.chinese && loaded.button_size == 2 && loaded.hide_shortcuts && loaded.no_shadow
        );
        #[cfg(target_os = "macos")]
        assert!(loaded.show_menu_bar);
        assert_eq!(loaded.keys, ["A", "B"]);
        assert_eq!(loaded.reduce_motion, Some(true));
    }
    #[test]
    fn recording_and_image_destinations_are_independent() {
        let root = std::env::temp_dir();
        let prefs = Preferences {
            folder: Some(root.join("videos")),
            export_folder: Some(root.join("images")),
            ..Default::default()
        };
        let mut saved: Preferences =
            serde_json::from_slice(&serde_json::to_vec(&prefs).unwrap()).unwrap();
        assert_eq!(saved.destination("export"), prefs.export_folder);
        assert_eq!(saved.destination("record"), prefs.folder);
        saved.export_folder = None;
        assert_eq!(saved.destination("export"), dirs::download_dir());
        assert_eq!(saved.destination("record"), prefs.folder);
        assert_eq!(saved.destination("drag"), None);
    }
    #[test]
    fn key_validation_and_wire_contract() {
        let mut config = Preferences::default();
        for (a, b, ok) in [
            ("", "", true),
            ("A", "B", true),
            ("A", "A", false),
            ("AB", "", false),
            ("1", "", false),
        ] {
            config.keys = [a.into(), b.into()];
            assert_eq!(config.valid(), ok)
        }
        let cmd = Command {
            chinese: crate::chinese(),
            action: "record",
            audio: false,
            shadows: true,
            directory: None,
            drag_path: None,
            export: None,
            capture_key: "X",
            stop_key: "Z",
            hide_shortcuts: false,
            #[cfg(target_os = "macos")]
            show_menu_bar: false,
        };
        let v = serde_json::to_value(cmd).unwrap();
        assert_eq!(v["captureKey"], "X");
        assert_eq!(v["stopKey"], "Z");
        assert_eq!(v["audio"], false);
    }
}
