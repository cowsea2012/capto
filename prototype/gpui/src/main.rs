#![cfg_attr(all(windows, feature = "installed"), windows_subsystem = "windows")]
include!(concat!(env!("OUT_DIR"), "/messages.rs"));
static CHINESE: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);
fn chinese() -> bool {
    CHINESE.load(std::sync::atomic::Ordering::Relaxed)
}
fn set_chinese(value: bool) {
    CHINESE.store(value, std::sync::atomic::Ordering::Relaxed)
}

const INSTALLED: bool = cfg!(feature = "installed");
const APP_NAME: &str = if INSTALLED {
    tr!("main.product")
} else {
    tr!("main.lab")
};
mod color_picker;
mod icons;
mod input;
mod model;
mod native;
mod page;
mod recovery;
mod session;
mod settings;
mod shortcuts;
mod store;
#[cfg(test)]
mod tests;
mod view;
#[cfg(windows)]
mod win_clipboard;
#[cfg(windows)]
mod win_cursor;
use Tool::*;
use gpui::{prelude::*, *};
use input::TextInput;
use model::{Brush, Doc, Ink, Mark, P, R, Tool, p};
use page::Page;
use std::{cell::Cell, path::PathBuf, rc::Rc, sync::Arc, time::Duration};
#[derive(Clone, Copy, PartialEq, Debug)]
enum Cmd {
    Native(session::NativeAction),
    Pick(Tool),
    Color(u32),
    Weight(i8),
    Fill,
    Undo,
    Redo,
    Copy,
    CopyObject,
    Paste,
    PasteImage,
    Duplicate,
    Delete,
    Layer(bool),
    Move(i8, i8),
    Minus,
    Plus,
    Fit,
    Actual,
    Cancel,
    Commit,
    New,
    Open,
    Save,
    Export(bool),
    ExportCurrent,
    Rotate(u8),
    Size,
    Lock,
    History,
    Restore(usize),
    Quality(i8),
}
#[derive(Clone, Copy, PartialEq, Eq, Default)]
pub(crate) enum HoverTarget {
    #[default]
    None,
    Object,
    Handle,
}

enum Drag {
    Draw(Mark),
    Change {
        index: usize,
        handle: Option<usize>,
        start: P,
        reedit: bool,
    },
    CropBox(P),
    Pan(Point<Pixels>, Point<Pixels>),
}
struct Edit {
    at: P,
    #[cfg(target_os = "macos")]
    input: native::CanvasInput,
    #[cfg(not(target_os = "macos"))]
    input: Entity<TextInput>,
    existing: Option<usize>,
}
struct Lab {
    session: session::Session,
    layout: view::Layout,
    focus: FocusHandle,
    page: Page,
    tool: Tool,
    brush: Brush,
    colors: Vec<u32>,
    has_style: bool,
    selected: Option<usize>,
    zoom: Option<f32>,
    scale: f32,
    origin: Rc<Cell<(f32, f32)>>,
    scroll: ScrollHandle,
    space: bool,
    hover: HoverTarget,
    drag: Option<Drag>,
    preview: Option<Doc>,
    crop: Option<R>,
    edit: Option<Edit>,
    size_input: Option<Entity<TextInput>>,
    lock: bool,
    texture: Option<Arc<RenderImage>>,
    raster_cache: (u32, u32, Vec<u8>),
    raster_version: usize,
    preview_frame: (f32, f32, u32, u32),
    picker: color_picker::ColorPicker,
    slider_bounds: Rc<Cell<Bounds<Pixels>>>,
    slider_drag: Option<Option<(usize, Brush)>>,
    dirty: bool,
    status: String,
    serial: usize,
    root: Option<PathBuf>,
    failed: bool,
    history: Vec<recovery::Card>,
    loading: Option<Task<()>>,
    replacements: recovery::Replacements,
    hint: Option<usize>,
    drag_file: Option<tempfile::TempDir>,
    busy: bool,
    export_jpeg: bool,
    paste_seq: (String, usize),
    pristine: bool,
}
impl Lab {
    fn new(cx: &mut Context<Self>) -> Self {
        let prefs = session::Preferences::load();
        set_chinese(prefs.chinese);
        if let Some(reduce) = prefs.reduce_motion {
            cx.set_reduce_motion(reduce);
        }
        let root = store::root().ok();
        let restored = root.as_ref().and_then(|r| {
            store::work_list(r)
                .iter()
                .find_map(|d| store::resume(r, d).ok())
        });
        let pristine = restored.is_none();
        let style = root.as_ref().and_then(|root| {
            let bytes = std::fs::read(root.parent()?.join("style.json")).ok()?;
            serde_json::from_slice::<(Brush, Vec<u32>)>(&bytes)
                .ok()
                .filter(|(b, c)| b.valid() && c.len() <= 10 && c.iter().all(|&v| v <= 0xffffff))
        });
        let has_style = style.is_some();
        let (brush, colors) = style.unwrap_or_default();
        Self {
            session: session::Session::with_preferences(prefs),
            layout: Default::default(),
            focus: cx.focus_handle(),
            page: restored.unwrap_or_else(Page::blank),
            tool: Arrow,
            brush,
            colors,
            has_style,
            selected: None,
            zoom: None,
            scale: 1.,
            origin: Default::default(),
            scroll: Default::default(),
            space: false,
            hover: HoverTarget::None,
            drag: None,
            preview: None,
            crop: None,
            edit: None,
            size_input: None,
            lock: true,
            texture: None,
            raster_cache: (0, 0, vec![]),
            raster_version: 0,
            preview_frame: (0., 0., 0, 0),
            picker: Default::default(),
            slider_bounds: Default::default(),
            slider_drag: None,
            dirty: true,
            status: if pristine {
                tr!("main.draw_arrow")
            } else {
                tr!("main.resumed")
            }
            .into(),
            serial: 0,
            root,
            failed: false,
            history: vec![],
            loading: None,
            replacements: Default::default(),
            hint: None,
            drag_file: None,
            busy: false,
            export_jpeg: false,
            paste_seq: Default::default(),
            pristine,
        }
    }
    fn remember_style(&mut self) {
        let [r, g, b, _] = self.brush.color.bytes();
        let color = u32::from_be_bytes([0, r, g, b]);
        self.colors.retain(|v| *v != color);
        self.colors.insert(0, color);
        self.colors.truncate(10);
        self.has_style = true;
        if let Some(dir) = self.root.as_ref().and_then(|r| r.parent())
            && let Ok(bytes) = serde_json::to_vec(&(self.brush, &self.colors))
            && (std::fs::create_dir_all(dir).is_err()
                || store::atomic(&dir.join("style.json"), &bytes).is_err())
        {
            self.note(tr!("main.save_brush_failed"));
        }
    }
    fn note(&mut self, s: impl Into<String>) {
        self.status = s.into();
        self.serial += 1
    }
    fn checkpoint(&mut self, draft: Option<&Doc>) -> bool {
        self.failed = !self
            .root
            .as_ref()
            .is_some_and(|r| store::checkpoint(r, &mut self.page, draft).is_ok());
        !self.failed
    }
    fn commit(&mut self, d: Doc) -> bool {
        self.dirty = true;
        let added = d.objects.len() > self.page.doc.objects.len();
        match self.page.commit(d) {
            Ok(changed) => {
                if changed {
                    self.replacements.branch();
                    self.hint = None;
                    self.pristine = false;
                    self.checkpoint(None);
                    if added {
                        self.remember_style();
                    }
                }
                true
            }
            Err(_) => {
                self.note(tr!("main.limit_exceeded"));
                false
            }
        }
    }
    fn apply(&mut self, i: usize, m: Mark) {
        let mut d = self.page.doc.clone();
        if i == d.objects.len() {
            d.objects.push(m)
        } else {
            d.objects[i] = m
        }
        d.expand(i);
        if self.commit(d) {
            self.selected = Some(i)
        }
    }
    fn text_value(&self, finish: bool, _cx: &App) -> Option<String> {
        let edit = self.edit.as_ref()?;
        #[cfg(target_os = "macos")]
        {
            edit.input.snapshot(finish)
        }
        #[cfg(not(target_os = "macos"))]
        {
            let _ = finish;
            let input = edit.input.read(_cx);
            input
                .marked_range
                .is_none()
                .then(|| input.content.to_string())
        }
    }
    fn text_doc(&self, value: String) -> Option<Doc> {
        let edit = self.edit.as_ref()?;
        let mut d = self.page.doc.clone();
        if value.trim().is_empty() {
            d.objects.remove(edit.existing?);
        } else {
            let i = edit.existing.unwrap_or(d.objects.len());
            if i == d.objects.len() {
                d.objects.push(Mark::new(Text, edit.at, self.brush))
            }
            d.objects[i].style = self.brush;
            d.objects[i].text = value.replace("\r\n", "\n").replace('\r', "\n");
            d.expand(i);
        }
        Some(d)
    }
    fn text_changed(&mut self, cx: &mut Context<Self>) {
        // Marked text belongs to the IME, never to the recovery file.
        if let Some(value) = self.text_value(false, cx) {
            let draft = self.text_doc(value);
            self.checkpoint(draft.as_ref());
        }
        cx.notify()
    }
    fn live_text_font_px(&self) -> f64 {
        let doc = &self.page.doc;
        let scale = if doc.quarter_turns.is_multiple_of(2) {
            doc.output_width
        } else {
            doc.output_height
        } as f64
            / doc.crop.width;
        (self.brush.font_size * scale * self.scale as f64).clamp(14., 96.)
    }
    pub(crate) fn sync_live_text_style(&mut self, cx: &mut Context<Self>) {
        let font = self.live_text_font_px();
        let ink = self.current_ink_rgb();
        if let Some(edit) = &self.edit {
            #[cfg(target_os = "macos")]
            {
                let _ = cx;
                edit.input.set_style(font, ink);
            }
            #[cfg(windows)]
            edit.input
                .update(cx, |inp, cx| inp.set_annotation_style(font as f32, ink, cx));
            #[cfg(not(any(target_os = "macos", windows)))]
            let _ = (font, ink, edit, cx);
        }
    }
    fn start_text(
        &mut self,
        at: P,
        existing: Option<usize>,
        w: &mut Window,
        cx: &mut Context<Self>,
    ) {
        let value = existing
            .map(|i| self.page.doc.objects[i].text.clone())
            .unwrap_or_default();
        w.prevent_default();
        let font = self.live_text_font_px();
        let ink = self.current_ink_rgb();
        #[cfg(target_os = "macos")]
        let input = {
            let Some(bridge) = self.session.bridge.as_ref() else {
                self.note(tr!("main.text_unavailable"));
                return;
            };
            match native::CanvasInput::new(bridge.1, &value, font, ink, w, cx) {
                Ok(input) => {
                    input.view.focus_handle(cx).focus(w, cx);
                    input
                }
                Err(e) => {
                    eprintln!("Native editor: {e}");
                    self.note(tr!("main.text_unavailable"));
                    return;
                }
            }
        };
        #[cfg(not(target_os = "macos"))]
        let input = {
            let input = cx.new(|cx| TextInput::annotation(value, font as f32, ink, cx));
            input.read(cx).focus_handle(cx).focus(w, cx);
            cx.observe(&input, |s, _, cx| s.text_changed(cx)).detach();
            input
        };
        self.dirty = true;
        self.edit = Some(Edit {
            at,
            input,
            existing,
        });
        self.note(if self.session.prefs.hide_shortcuts {
            tr!("main.editing_text")
        } else if cfg!(target_os = "macos") {
            tr!("main.text_keys")
        } else {
            tr!("main.single_line_keys")
        });
    }
    fn finish(&mut self, save: bool, w: &mut Window, cx: &mut Context<Self>) -> bool {
        if self.edit.is_some() {
            let draft = if save {
                let Some(value) = self.text_value(true, cx) else {
                    self.note(tr!("main.finish_composition"));
                    return false;
                };
                self.text_doc(value)
            } else {
                None
            };
            if let Some(d) = draft {
                let deleted = d.objects.len() < self.page.doc.objects.len();
                let index = self
                    .edit
                    .as_ref()
                    .unwrap()
                    .existing
                    .unwrap_or(self.page.doc.objects.len());
                if !self.commit(d) {
                    return false;
                }
                self.selected = (!deleted).then_some(index);
            } else {
                self.checkpoint(None);
            }
            self.edit = None;
            self.dirty = true;
        }
        self.focus.focus(w, cx);
        true
    }
    fn close(&mut self, w: &mut Window, cx: &mut Context<Self>) -> bool {
        if self.session.running() {
            self.note(tr!("main.finish_capture"));
            cx.notify();
            return false;
        }
        if self.picker.open || self.picker.eyedropper {
            self.close_color_picker(true, w, cx);
        }
        let ok = !self.busy && self.finish(true, w, cx) && (!self.failed || self.checkpoint(None));
        cx.notify();
        ok
    }
    fn show_history_feedback(&mut self, cx: &mut Context<Self>) {
        let token = self.serial;
        self.hint = Some(token);
        cx.spawn(async move |this, cx| {
            cx.background_executor().timer(Duration::from_secs(4)).await;
            let _ = this.update(cx, |s, cx| {
                if s.hint == Some(token) {
                    s.hint = None;
                    cx.notify();
                }
            });
        })
        .detach();
    }
    fn switch(&mut self, page: Page, _w: &mut Window, cx: &mut Context<Self>) {
        if page.session == self.page.session {
            self.note(tr!("main.current_work"));
            return;
        }
        if self.pristine {
            self.replace(page);
            return;
        }
        if self
            .root
            .as_ref()
            .is_some_and(|root| self.replacements.paste(root, &mut self.page, page).is_ok())
        {
            self.reset_view();
            self.note(tr!("main.opened"));
            self.show_history_feedback(cx);
        } else {
            self.note(tr!("main.checkpoint_failed"));
        }
    }
    fn replace(&mut self, mut next: Page) {
        if !self
            .root
            .as_ref()
            .is_some_and(|r| store::checkpoint(r, &mut next, None).is_ok())
        {
            self.note(tr!("main.checkpoint_failed"));
            return;
        }
        self.page = next;
        self.replacements = Default::default();
        self.reset_view();
        self.note(tr!("main.opened"))
    }
    fn reset_view(&mut self) {
        self.hint = None;
        self.hover = HoverTarget::None;
        self.drag = None;
        self.preview = None;
        self.size_input = None;
        self.pristine = false;
        self.failed = false;
        self.selected = None;
        self.zoom = None;
        self.crop = None;
        self.dirty = true;
        self.paste_seq = Default::default();
        self.scroll.set_offset(Default::default());
    }
    fn dropped(&mut self, paths: &ExternalPaths, w: &mut Window, cx: &mut Context<Self>) {
        if self.session.running()
            || self.busy
            || !self.history.is_empty()
            || !self.finish(true, w, cx)
        {
            return;
        }
        cx.notify();
        if let [path] = paths.paths() {
            match store::open(path) {
                Ok(page) => self.switch(page, w, cx),
                Err(_) => self.note(tr!("main.open_failed")),
            }
        } else {
            self.note(tr!("main.single_drop"))
        }
    }
    fn file(&mut self, cmd: Cmd, w: &mut Window, cx: &mut Context<Self>) {
        self.busy = true;
        if cmd == Cmd::Open {
            let rx = cx.prompt_for_paths(PathPromptOptions {
                files: true,
                directories: !cfg!(windows),
                multiple: false,
                prompt: Some(tr!("main.open_prompt").into()),
            });
            cx.spawn_in(w, async move |this, cx| {
                let result = rx.await;
                let _ = this.update_in(cx, |s, w, cx| {
                    s.busy = false;
                    match result {
                        Ok(Ok(Some(paths))) => {
                            if let Some(path) = paths.first() {
                                match store::open(path) {
                                    Ok(page) => s.switch(page, w, cx),
                                    Err(_) => s.note(tr!("main.invalid_file")),
                                }
                            }
                        }
                        Ok(Ok(None)) => {}
                        _ => s.note(tr!("main.dialog_failed")),
                    };
                    cx.notify()
                });
            })
            .detach();
            return;
        }
        if let Cmd::Export(jpeg) = cmd {
            self.export_jpeg = jpeg;
            let d = &self.page.doc;
            let bg = d.jpeg_background;
            if !self.session.send_export(
                "export",
                Some(native::ImageExport {
                    jpeg,
                    quality: d.jpeg_quality,
                    background: [bg.r, bg.g, bg.b],
                    path: None,
                }),
            ) {
                self.busy = false;
                self.note(tr!("main.dialog_failed"));
            }
            return;
        }
        let ext = match cmd {
            Cmd::Export(true) => "jpg",
            Cmd::Export(false) => "png",
            _ => "capto",
        };
        let home = dirs::document_dir()
            .or_else(dirs::home_dir)
            .unwrap_or_default();
        let rx = cx.prompt_for_new_path(&home, Some(&format!("{APP_NAME}.{ext}")));
        cx.spawn(async move |this, cx| {
            let result = rx.await;
            let _ = this.update(cx, |s, cx| {
                s.busy = false;
                match result {
                    Ok(Ok(Some(mut path))) => {
                        if !path
                            .extension()
                            .is_some_and(|e| e.eq_ignore_ascii_case(ext))
                        {
                            path.as_mut_os_string().push(format!(".{ext}"))
                        }
                        let res = if let Cmd::Export(jpeg) = cmd {
                            store::export(&mut s.page, &path, jpeg)
                        } else {
                            store::save(&mut s.page, &path)
                        };
                        s.note(if res.is_ok() {
                            if cmd == Cmd::Save {
                                tr!("main.saved")
                            } else {
                                tr!("main.exported")
                            }
                        } else if path.exists() {
                            tr!("main.name_taken")
                        } else {
                            tr!("main.write_failed")
                        })
                    }
                    Ok(Ok(None)) => {}
                    _ => s.note(tr!("main.dialog_failed")),
                };
                cx.notify()
            });
        })
        .detach()
    }
    fn paste(&mut self, image_only: bool, cx: &mut Context<Self>) {
        let Some(item) = cx.read_from_clipboard() else {
            self.note(tr!("main.empty_clipboard"));
            return;
        };
        let meta = item
            .metadata()
            .and_then(|m| m.strip_prefix("app.capto.lab/1/"));
        #[cfg(windows)]
        let annotation = (!image_only).then(win_clipboard::annotation).flatten();
        #[cfg(windows)]
        let meta = annotation.as_deref().or(meta);
        if !image_only && let Some(meta) = meta {
            if meta.len() <= 16 * 1024 * 1024
                && let Ok(mut mark) = serde_json::from_str::<Mark>(meta)
                && mark.validate().is_ok()
            {
                if self.paste_seq.0 != meta {
                    self.paste_seq = (meta.into(), 0)
                }
                let delta = 20. * (self.paste_seq.1 + 1) as f64;
                mark.id = uuid::Uuid::new_v4();
                mark.shift(p(delta, delta));
                let i = self.page.doc.objects.len();
                self.apply(i, mark);
                if self.selected == Some(i) {
                    self.paste_seq.1 += 1;
                    self.note(tr!("main.pasted_mark"))
                }
            } else {
                self.note(tr!("main.invalid_mark"))
            }
            return;
        }
        if let Some(page) = item.entries().iter().find_map(|e| {
            if let ClipboardEntry::Image(i) = e {
                Page::decode(i.bytes()).ok()
            } else {
                None
            }
        }) {
            if self.pristine {
                self.replace(page)
            } else if self
                .root
                .as_ref()
                .is_some_and(|root| self.replacements.paste(root, &mut self.page, page).is_ok())
            {
                self.reset_view();
                self.note(tr!("main.pasted_image"));
                self.show_history_feedback(cx);
            } else {
                self.note(tr!("main.paste_failed"));
            }
        } else {
            self.note(tr!("main.copy_first"))
        }
    }
    fn run(&mut self, cmd: Cmd, w: &mut Window, cx: &mut Context<Self>) {
        use Cmd::*;
        if let Native(action) = cmd {
            self.capture_action(action, w, cx);
            return;
        }
        if self.session.running() || self.session.settings.is_some() {
            return;
        }
        self.session.binding = None;
        #[cfg(windows)]
        {
            self.session.binding_tool = None;
        }
        if self.busy || (!self.history.is_empty() && !matches!(cmd, Cancel | Restore(_))) {
            return;
        }
        cx.notify();
        if self.edit.is_some() && matches!(cmd, Color(_) | Weight(_)) {
            if self.picker.open || self.picker.eyedropper {
                self.close_color_picker(true, w, cx);
            }
            match cmd {
                Color(c) => self.brush.color = Ink::rgb(c),
                Weight(n) => {
                    self.brush.font_size = (self.brush.font_size + n as f64 * 4.).clamp(4., 512.)
                }
                _ => {}
            }
            self.sync_live_text_style(cx);
            self.remember_style();
            self.note(tr!("main.style_applied"));
            return;
        }
        if !self.finish(cmd != Cancel, w, cx) {
            return;
        }
        if self.picker.open || self.picker.eyedropper {
            self.close_color_picker(cmd != Cancel, w, cx);
            if cmd == Cancel {
                return;
            }
        }
        self.drag = None;
        if self.preview.take().is_some() {
            self.dirty = true
        }
        if !matches!(cmd, Restore(_)) {
            self.dismiss_history(w)
        }
        if cmd != Commit && cmd != Lock && cmd != Size {
            self.size_input = None
        }
        if !matches!(cmd, Commit | Size | Lock | Minus | Plus | Fit | Actual) {
            self.crop = None
        }
        let mut d = self.page.doc.clone();
        match cmd {
            Native(_) => unreachable!(),
            Pick(tool) => {
                self.selected = None;
                self.tool = tool;
                self.note(match tool {
                    Select => tr!("main.select_help"),
                    Text => tr!("main.text_help"),
                    Crop if self.session.prefs.hide_shortcuts => tr!("main.crop_help"),
                    Crop => tr!("main.crop_keys"),
                    _ => tr!("main.draw_help"),
                })
            }
            Color(_) | Weight(_) | Fill => {
                let tool = self.selected.map_or(self.tool, |i| d.objects[i].tool);
                match cmd {
                    Color(c) => self.brush.color = Ink::rgb(c),
                    Fill => self.brush.filled = !self.brush.filled,
                    Weight(n) => {
                        if tool == Text || tool == Stamp {
                            self.brush.font_size =
                                (self.brush.font_size + n as f64 * 4.).clamp(4., 512.)
                        } else {
                            self.brush.width = (self.brush.width + n as f64).clamp(1., 256.)
                        }
                    }
                    _ => {}
                }
                if let Some(i) = self.selected {
                    let mut m = d.objects[i].clone();
                    m.style = self.brush;
                    self.apply(i, m)
                }
                if !self.failed {
                    self.note(tr!("main.style_applied"));
                    self.remember_style();
                }
            }
            Undo | Redo => {
                let undo = cmd == Undo;
                self.hint = None;
                if !(if undo {
                    self.page.can_undo()
                } else {
                    self.page.can_redo()
                }) {
                    if self.replacements.available(undo) {
                        if self.root.as_ref().is_some_and(|r| {
                            self.replacements.travel(r, &mut self.page, undo).is_ok()
                        }) {
                            self.reset_view();
                            self.note(if undo {
                                tr!("main.undo_paste")
                            } else {
                                tr!("main.redo_paste")
                            });
                        } else {
                            self.note(tr!("main.travel_failed"))
                        }
                    }
                    return;
                }
                self.selected = None;
                if cmd == Undo {
                    self.page.undo();
                    self.note(tr!("main.undo"))
                } else {
                    self.page.redo();
                    self.note(tr!("main.redo"))
                }
                self.dirty = true;
                self.checkpoint(None);
            }
            #[cfg(target_os = "macos")]
            CopyObject if self.selected.is_some() => {
                let m = &d.objects[self.selected.unwrap()];
                if let Ok(data) = serde_json::to_string(m) {
                    cx.write_to_clipboard(ClipboardItem::new_string_with_metadata(
                        APP_NAME.into(),
                        format!("app.capto.lab/1/{data}"),
                    ));
                    self.paste_seq = Default::default();
                    self.note(tr!("main.copied_mark"))
                }
            }
            Copy | CopyObject => match self.page.encode(false) {
                Ok(bytes) => {
                    #[cfg(windows)]
                    {
                        let mark = self
                            .selected
                            .filter(|_| cmd == CopyObject)
                            .and_then(|i| d.objects.get(i))
                            .and_then(|m| serde_json::to_string(m).ok());
                        if win_clipboard::write(w, &bytes, mark.as_deref()).is_err() {
                            self.note(tr!("main.clipboard_failed"));
                            return;
                        }
                        self.paste_seq = Default::default();
                    }
                    #[cfg(target_os = "macos")]
                    cx.write_to_clipboard(ClipboardItem::new_image(&Image::from_bytes(
                        ImageFormat::Png,
                        bytes,
                    )));
                    self.note(tr!("main.copied_png"))
                }
                Err(_) => self.note(tr!("main.encode_failed")),
            },
            Paste | PasteImage => self.paste(cmd == PasteImage, cx),
            Delete | Duplicate | Layer(_) | Move(..) => {
                if let Some(i) = self.selected {
                    let mut m = d.objects[i].clone();
                    match cmd {
                        Delete => {
                            d.objects.remove(i);
                            self.selected = None;
                            self.commit(d);
                        }
                        Duplicate => {
                            m.id = uuid::Uuid::new_v4();
                            m.shift(p(20., 20.));
                            self.apply(d.objects.len(), m)
                        }
                        Layer(top) => {
                            d.objects.remove(i);
                            let j = if top { d.objects.len() } else { 0 };
                            d.objects.insert(j, m);
                            self.selected = Some(j);
                            self.commit(d);
                        }
                        Move(x, y) => {
                            m.shift(p(x.into(), y.into()));
                            self.apply(i, m)
                        }
                        _ => {}
                    }
                }
            }
            New => self.switch(Page::blank(), w, cx),
            ExportCurrent => self.file(Export(self.export_jpeg), w, cx),
            Open | Save | Export(_) => self.file(cmd, w, cx),
            History => {
                self.hint = None;
                self.show_history(w, cx)
            }
            Restore(i) => {
                let path = self.history.get(i).map(|card| card.path.clone());
                self.dismiss_history(w);
                if let Some(path) = path {
                    match store::root().and_then(|root| store::resume(&root, &path)) {
                        Ok(page) => self.switch(page, w, cx),
                        Err(_) => self.note(tr!("main.restore_failed")),
                    }
                }
            }
            Rotate(n) => {
                d.rotate(n);
                self.commit(d);
                self.note(tr!("main.rotated"))
            }
            Size => {
                let mut dims = d.clone();
                if let Some(r) = self.crop {
                    dims.trim(r)
                }
                let input = cx.new(|cx| {
                    TextInput::preset(format!("{}x{}", dims.output_width, dims.output_height), cx)
                });
                w.prevent_default();
                input.read(cx).focus_handle(cx).focus(w, cx);
                self.size_input = Some(input);
                self.note(tr!("main.size_prompt"))
            }
            Lock => {
                self.lock = !self.lock;
                if let Some(v) = &self.size_input {
                    w.prevent_default();
                    v.read(cx).focus_handle(cx).focus(w, cx)
                }
            }
            Commit => {
                if let Some(input) = self.size_input.clone() {
                    let s = input.read(cx).content.replace(['×', 'X'], "x");
                    let mut values = s.split('x').map(|s| s.trim().parse::<u32>().ok());
                    let width = values.next().flatten().unwrap_or(0);
                    let second = values.next();
                    let mut height = second.flatten().unwrap_or(0);
                    if self.lock && self.crop.is_none() {
                        height = (width as f64 * d.output_height as f64 / d.output_width as f64)
                            .round() as u32
                    }
                    if !model::allowed(width, height)
                        || second == Some(None)
                        || values.next().is_some()
                    {
                        self.note(tr!("main.invalid_size"));
                        w.prevent_default();
                        input.read(cx).focus_handle(cx).focus(w, cx);
                        return;
                    }
                    if let Some(r) = self.crop {
                        let tl = R::new(d.output(r.a()), d.output(r.b())).a();
                        if tl.x + width as f64 > d.output_width as f64 + 0.5
                            || tl.y + height as f64 > d.output_height as f64 + 0.5
                        {
                            self.note(tr!("main.crop_outside"));
                            w.prevent_default();
                            input.read(cx).focus_handle(cx).focus(w, cx);
                            return;
                        }
                        d.trim(R::new(
                            d.source(tl),
                            d.source(tl + p(width.into(), height.into())),
                        ))
                    } else {
                        d.output_width = width;
                        d.output_height = height
                    }
                    self.size_input = None;
                    self.crop = None;
                    if self.commit(d) {
                        self.note(tr!("main.resized"))
                    }
                } else if let Some(r) = self.crop.take() {
                    d.trim(r);
                    self.commit(d);
                    self.note(tr!("main.cropped"))
                }
            }
            Cancel => {
                self.selected = None;
                self.note(tr!("main.cancelled"))
            }
            Quality(step) => {
                d.jpeg_quality =
                    ((d.jpeg_quality * 100.).round() + step as f64).clamp(1., 100.) / 100.;
                if self.commit(d) {
                    self.note(tr_format!(
                        "main.jpeg_quality",
                        self.page.doc.jpeg_quality * 100.
                    ))
                }
            }
            Fit => {
                self.zoom = None;
                self.scroll.set_offset(Default::default());
                self.note(tr!("main.fit"))
            }
            Actual => {
                self.zoom = Some(1.);
                self.note(tr!("main.actual"))
            }
            Plus | Minus => {
                self.zoom =
                    Some((self.scale * if cmd == Plus { 1.25 } else { 0.8 }).clamp(0.01, 8.));
                self.note(tr!("main.zoom"))
            }
        }
    }
    fn key(&mut self, e: &KeyDownEvent, w: &mut Window, cx: &mut Context<Self>) {
        use Cmd::*;
        let k = &e.keystroke;
        let m = k.modifiers;
        let key = k.key.as_str();
        let primary = if cfg!(target_os = "macos") {
            m.platform
        } else {
            m.control
        };
        if self.bind_key(key, m, cx) {
            cx.stop_propagation();
            return;
        }
        if primary && key == "q" {
            if self.close(w, cx) {
                cx.quit()
            }
            return;
        }
        if self.session.settings.is_some() {
            cx.stop_propagation();
            match key {
                "escape" => self.capture_action(session::NativeAction::Editor, w, cx),
                "tab" if m.shift => w.focus_prev(cx),
                "tab" => w.focus_next(cx),
                _ => {}
            }
            return;
        }
        if self.session.running() {
            return;
        }
        if self.picker.eyedropper {
            if key == "escape" {
                self.picker.eyedropper = false;
                self.picker.hover_color = None;
                self.note(tr!("main.cancelled"));
                cx.stop_propagation();
                cx.notify();
            }
            return;
        }
        if self.picker.open {
            match key {
                "escape" => {
                    self.close_color_picker(false, w, cx);
                    cx.stop_propagation();
                }
                "enter" => {
                    self.close_color_picker(true, w, cx);
                    cx.stop_propagation();
                }
                _ => {}
            }
            return;
        }
        let cmd = if self.edit.is_some() || self.size_input.is_some() {
            #[cfg(target_os = "macos")]
            if self.edit.is_some() {
                return;
            }
            #[cfg(not(target_os = "macos"))]
            if self
                .edit
                .as_ref()
                .is_some_and(|e| e.input.read(cx).marked_range.is_some())
            {
                return;
            }
            #[cfg(windows)]
            if key == "enter"
                && !primary
                && let Some(edit) = &self.edit
            {
                edit.input.update(cx, |input, cx| input.newline(w, cx));
                cx.stop_propagation();
                w.prevent_default();
                return;
            }
            match key {
                "escape" if self.edit.is_some() => Commit,
                "escape" => Cancel,
                "enter" => Commit,
                _ => return,
            }
        } else if !primary && key == "space" {
            self.space = true;
            cx.notify();
            return;
        } else if let Some(cmd) = self.session.prefs.editor_command(key, primary, m) {
            cmd
        } else {
            return;
        };
        cx.stop_propagation();
        self.run(cmd, w, cx)
    }
    fn pos(&self, v: Point<Pixels>) -> P {
        let (x, y) = self.origin.get();
        self.page.doc.source(p(
            ((f32::from(v.x) - x) / self.scale).into(),
            ((f32::from(v.y) - y) / self.scale).into(),
        ))
    }
    pub(crate) fn hit_target(
        &self,
        position: Point<Pixels>,
        alt: bool,
    ) -> (Option<usize>, Option<usize>) {
        if alt || self.tool == Crop || self.space || self.edit.is_some() || self.crop.is_some() {
            return (None, None);
        }
        let at = self.pos(position);
        let d = &self.page.doc;
        let inside = d.crop.contains(at);
        let tolerance = 6. / self.scale as f64 * d.crop.width
            / if d.quarter_turns.is_multiple_of(2) {
                d.output_width
            } else {
                d.output_height
            } as f64;
        let handle = self.selected.and_then(|i| {
            d.objects
                .get(i)?
                .handles()
                .iter()
                .position(|&q| (d.output(q) - d.output(at)).length() * self.scale as f64 <= 9.)
        });
        if handle.is_some() {
            return (self.selected, handle);
        }
        let hit = if inside {
            d.objects.iter().rposition(|m| m.hit(at, tolerance))
        } else {
            None
        };
        (hit, None)
    }
    pub(crate) fn update_hover(
        &mut self,
        position: Point<Pixels>,
        alt: bool,
        cx: &mut Context<Self>,
    ) {
        let next = if self.drag.is_some()
            || self.session.running()
            || self.busy
            || !self.history.is_empty()
            || self.picker.open
            || self.picker.eyedropper
            || self.size_input.is_some()
        {
            HoverTarget::None
        } else {
            match self.hit_target(position, alt) {
                (Some(_), Some(_)) => HoverTarget::Handle,
                (Some(_), None) => HoverTarget::Object,
                _ => HoverTarget::None,
            }
        };
        if self.hover != next {
            self.hover = next;
            cx.notify();
        }
    }
    fn down(&mut self, e: &MouseDownEvent, w: &mut Window, cx: &mut Context<Self>) {
        if self.session.running()
            || self.busy
            || !self.history.is_empty()
            || self.size_input.is_some()
        {
            return;
        }
        if self.picker.eyedropper {
            if let Some(color) = self.sample_canvas_at(e.position) {
                self.picker.set_rgb(color);
                self.picker.eyedropper = false;
                self.picker.hover_color = None;
                self.sync_picker_hex(cx);
                self.preview_picker_color(color, cx);
                self.note(tr_format!(
                    "view.custom_color_applied",
                    color_picker::format_hex(color)
                ));
            }
            return;
        }
        if self.picker.open {
            self.close_color_picker(true, w, cx);
            return;
        }
        let editing = self.edit.is_some();
        let had_selection = self.selected.is_some();
        if !self.finish(true, w, cx) {
            return;
        }
        cx.notify();
        if self.space {
            self.drag = Some(Drag::Pan(e.position, self.scroll.offset()));
            return;
        }
        let at = self.pos(e.position);
        let d = &self.page.doc;
        let inside = d.crop.contains(at);
        let clamped_in_crop = p(
            at.x.clamp(d.crop.x, d.crop.b().x),
            at.y.clamp(d.crop.y, d.crop.b().y),
        );
        if self.tool == Crop {
            self.crop = None;
            self.drag = Some(Drag::CropBox(clamped_in_crop));
            return;
        }
        let (hit, handle) = self.hit_target(e.position, e.modifiers.alt);
        if let Some(i) = hit {
            let reedit = self.selected == Some(i) && d.objects[i].tool == Text && handle.is_none();
            self.selected = Some(i);
            self.brush = d.objects[i].style;
            self.drag = Some(Drag::Change {
                index: i,
                handle,
                start: at,
                reedit,
            });
            self.note(tr!("main.move_help"));
            return;
        }
        self.selected = None;
        if self.tool == Text {
            if !editing && (inside || !had_selection || e.modifiers.alt) {
                self.start_text(at, None, w, cx)
            }
            return;
        }
        if self.tool != Select {
            let start = if self.tool == Pixelate {
                clamped_in_crop
            } else {
                at
            };
            self.drag = Some(Drag::Draw(Mark::new(self.tool, start, self.brush)))
        }
    }
    fn motion(&mut self, position: Point<Pixels>, cx: &mut Context<Self>) {
        if self.drag.is_none() {
            return;
        }
        let q = self.pos(position);
        let d = &self.page.doc;
        cx.notify();
        match self.drag.as_mut().unwrap() {
            Drag::Pan(start, offset) => self.scroll.set_offset(*offset + (position - *start)),
            Drag::CropBox(a) => {
                let r = d.crop.intersect(R::new(*a, q));
                self.crop = (r.width >= 1. && r.height >= 1.).then_some(r)
            }
            Drag::Draw(m) => {
                let start = m.points[0];
                let distance = (d.output(q) - d.output(start)).length() * self.scale as f64;
                if matches!(m.tool, Pen | Highlight) {
                    if m.points.len() < 100000 && (*m.points.last().unwrap() - q).length() >= 0.5 {
                        m.points.push(q)
                    }
                } else if m.tool == Pixelate {
                    m.points[1] = p(
                        q.x.clamp(d.crop.x, d.crop.b().x),
                        q.y.clamp(d.crop.y, d.crop.b().y),
                    );
                } else {
                    m.points[1] = q
                }
                let valid = if matches!(m.tool, Pen | Highlight) {
                    m.points.len() > 2
                } else if m.tool == Arrow {
                    model::arrow_long_enough(distance)
                } else if m.tool == Line {
                    distance >= 2.
                } else {
                    let r = m.bounds();
                    r.width >= 1. && r.height >= 1.
                };
                self.preview = valid.then(|| {
                    let mut copy = d.clone();
                    let idx = copy.objects.len();
                    copy.objects.push(m.clone());
                    let mut expanded = copy.clone();
                    expanded.expand(idx);
                    if expanded.validate().is_ok() {
                        expanded
                    } else {
                        copy
                    }
                });
                self.dirty = true
            }
            Drag::Change {
                index,
                handle,
                start,
                ..
            } => {
                let delta = q - *start;
                self.preview = ((d.output(q) - d.output(*start)).length() * self.scale as f64
                    >= 2.)
                    .then(|| {
                        let mut copy = d.clone();
                        let m = &mut copy.objects[*index];
                        if let Some(i) = handle {
                            m.resize(*i, q)
                        } else {
                            m.shift(delta)
                        }
                        let mut expanded = copy.clone();
                        expanded.expand(*index);
                        if expanded.validate().is_ok() {
                            expanded
                        } else {
                            copy
                        }
                    });
                self.dirty = true
            }
        }
    }
    fn up(&mut self, e: &MouseUpEvent, w: &mut Window, cx: &mut Context<Self>) {
        #[cfg(windows)]
        {
            self.session.drag_start = None;
        }
        if self.picker.drag.is_some() {
            self.update_picker_drag(e.position, cx);
            self.picker.drag = None;
            return;
        }
        if let Some(orig) = self.slider_drag.take() {
            self.update_slider_drag(e.position, cx);
            self.preview = None;
            self.dirty = true;
            if let Some((i, orig_brush)) = orig
                && i < self.page.doc.objects.len()
                && self.brush != orig_brush
            {
                let mut m = self.page.doc.objects[i].clone();
                m.style = self.brush;
                self.apply(i, m);
            }
            if !self.failed {
                self.remember_style();
                self.note(tr!("main.style_applied"));
            }
            cx.notify();
            return;
        }
        self.motion(e.position, cx);
        let Some(drag) = self.drag.take() else { return };
        if let Some(mut d) = self.preview.take() {
            let i = match drag {
                Drag::Change { index, .. } => index,
                _ => d.objects.len() - 1,
            };
            d.expand(i);
            if self.commit(d) {
                self.selected = Some(i);
                self.note(tr!("main.checkpoint_saved"))
            }
        } else if let Drag::Change {
            index,
            reedit: true,
            ..
        } = drag
        {
            self.start_text(
                self.page.doc.objects[index].bounds().a(),
                Some(index),
                w,
                cx,
            )
        }
        self.update_hover(e.position, e.modifiers.alt, cx);
        cx.notify()
    }
}
fn main() {
    if let [flag, dir] = std::env::args_os().skip(1).collect::<Vec<_>>().as_slice()
        && flag == "--audit-recovery"
    {
        if let Err(e) = store::audit(dir.as_ref()) {
            eprintln!("{e}");
            std::process::exit(1)
        }
        return;
    }
    if let [flag, from, to] = std::env::args_os().skip(1).collect::<Vec<_>>().as_slice()
        && flag == "--roundtrip"
    {
        let result =
            store::open(from.as_ref()).and_then(|mut page| store::save(&mut page, to.as_ref()));
        if let Err(e) = result {
            eprintln!("{e}");
            std::process::exit(1)
        }
        return;
    }
    let application = gpui_platform::application().with_quit_mode(QuitMode::LastWindowClosed);
    let (files, incoming) = async_channel::unbounded::<PathBuf>();
    for path in std::env::args_os()
        .skip(1)
        .map(PathBuf::from)
        .filter(|p| p.exists())
    {
        let _ = files.try_send(path);
    }
    #[cfg(windows)]
    if INSTALLED {
        use std::io::BufRead;
        let tx = files.clone();
        std::thread::spawn(move || {
            for line in std::io::stdin()
                .lock()
                .lines()
                .map_while(std::result::Result::ok)
            {
                if let Ok(paths) = serde_json::from_str::<Vec<PathBuf>>(&line) {
                    let _ = tx.try_send(PathBuf::new());
                    for path in paths {
                        let _ = tx.try_send(path);
                    }
                }
            }
        });
    }
    application.on_open_urls(move |urls| {
        for value in urls {
            if let Ok(url) = url::Url::parse(&value)
                && let Ok(path) = url.to_file_path()
            {
                let _ = files.try_send(path);
            }
        }
    });
    application.on_reopen(|cx| {
        if let Some(window) = cx.windows().first().copied() {
            let _ = window.update(cx, |_, w, cx| {
                w.activate_window();
                cx.activate(true)
            });
        }
    });
    application.run(move |cx| {
        input::bind(cx);
        let bounds = Bounds::centered(None, size(px(1140.), px(800.)), cx);
        let opening = cx.open_window(
            WindowOptions {
                window_bounds: Some(WindowBounds::Windowed(bounds)),
                window_min_size: Some(size(px(960.), px(600.))),
                titlebar: Some(TitlebarOptions {
                    title: Some(
                        if INSTALLED {
                            tr!("main.product")
                        } else {
                            tr!("main.lab_title")
                        }
                        .into(),
                    ),
                    ..Default::default()
                }),
                ..Default::default()
            },
            |_, cx| cx.new(Lab::new),
        );
        cx.spawn(async move |cx| {
            let win = opening.await?;
            cx.update(|cx| {
                win.update(cx, |lab, w, cx| {
                    lab.focus.focus(w, cx);
                    lab.attach(w, cx);
                    cx.spawn_in(w, async move |this, cx| {
                        while let Ok(path) = incoming.recv().await {
                            loop {
                                match this.update_in(cx, |s, w, cx| {
                                    // Reopening the app must reach the recording controls immediately.
                                    // A file import can still wait until editing or capture finishes.
                                    if path.as_os_str().is_empty() {
                                        s.session.send("show");
                                        w.activate_window();
                                        cx.activate(true);
                                        return true;
                                    }
                                    if s.busy
                                        || s.session.running()
                                        || s.session.settings.is_some()
                                        || s.drag.is_some()
                                        || s.edit.is_some()
                                        || !s.history.is_empty()
                                    {
                                        return false;
                                    }
                                    w.activate_window();
                                    cx.activate(true);
                                    s.dropped(&ExternalPaths(vec![path.clone()].into()), w, cx);
                                    true
                                }) {
                                    Ok(false) => {
                                        cx.background_executor()
                                            .timer(Duration::from_millis(250))
                                            .await
                                    }
                                    Ok(true) => break,
                                    Err(_) => return,
                                }
                            }
                        }
                    })
                    .detach();
                    let view = cx.weak_entity();
                    w.on_window_should_close(cx, move |w, cx| {
                        view.update(cx, |s, cx| {
                            if s.session.settings.is_some() {
                                s.capture_action(session::NativeAction::Editor, w, cx);
                                return false;
                            }
                            if !s.close(w, cx) {
                                return false;
                            }
                            if s.session.ready {
                                s.dismiss_history(w);
                                s.drag = None;
                                s.preview = None;
                                s.dirty = true;
                                s.capture_action(session::NativeAction::Hide, w, cx);
                                false
                            } else {
                                true
                            }
                        })
                        .unwrap_or(true)
                    });
                    cx.activate(true)
                })
            })?;
            gpui::Result::<()>::Ok(())
        })
        .detach_and_log_err(cx);
    })
}
