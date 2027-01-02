use super::*;
use crate::{
    color_picker::{format_hex, rainbow_wheel_image},
    icons::{Icon, icon, make_tooltip},
};
use Cmd::*;
use session::{NativeAction as N, State};

// 5-Zone Unified Surface & Elevation Palette (macOS & Windows identical)
const BG_STAGE: u32 = 0x0e1116;
const BG_TOP: u32 = 0x21262f;
const BG_SUB: u32 = 0x171b22;
const BG_RAIL: u32 = 0x1c212a;
const BG_PILL: u32 = 0x141820;
const BG_CARD: u32 = 0x141820;
const BG_TILE: u32 = 0x232934;
const BG_TILE_HOVER: u32 = 0x2c3442;
const BG_BTN: u32 = 0x252c37;
const BG_ACTIVE: u32 = 0x20426e;
const BG_CAPTURE_PRIMARY: u32 = 0x244f85;
const BG_CONTEXT_MODE: u32 = 0x17202e;
const BG_RECORD_BAR: u32 = 0x2a1a22;
const BG_STOP: u32 = 0xd13a4e;

const BORDER_ZONE: u32 = 0x303846;
const BORDER_PILL: u32 = 0x2c3442;
const BORDER_TILE: u32 = 0x2e3644;
const BORDER_ACTIVE: u32 = 0x67b1ff;

const TEXT: u32 = 0xeef2f8;
const ICON_FG: u32 = 0xd7e0ec;
const MUTED: u32 = 0x98a5b8;
const SUBTLE: u32 = 0x6e7b8f;
const BLUE: u32 = 0x5ea9ff;
const CTA_BG: u32 = 0x4da3ff;
const CTA_TEXT: u32 = 0x08182b;
const DANGER_FG: u32 = 0xee828e;

const PRESET_COLORS: [(&str, u32); 8] = [
    ("view.pink", 0xff296e),
    ("view.orange", 0xff932c),
    ("view.yellow", 0xfacc15),
    ("view.green", 0x10b981),
    ("view.blue", 0x1674dd),
    ("view.purple", 0x8b5cf6),
    ("view.white", 0xffffff),
    ("view.black", 0x090b0f),
];

#[derive(Clone, Copy, PartialEq, Eq)]
enum IconTone {
    Normal,
    Primary,
    Danger,
}

#[derive(Clone, Copy, Default)]
pub(super) struct Layout {
    pub header: f32,
    pub sub: f32,
    pub bottom: f32,
    pub rail: f32,
    pub tile_w: f32,
    pub tile_h: f32,
    pub crop_h: f32,
    pub tool_icon: f32,
    pub bar_icon: f32,
    pub btn_h: f32,
    pub swatch: f32,
    pub recent_swatch: f32,
    pub text: f32,
}

impl Layout {
    fn new(_width: f32, height: f32, size: u8, _hints: bool) -> Self {
        let step = size.min(2) as f32;
        let header = 44. + step * 4.;
        let sub = 36. + step * 4.;
        let bottom = 34. + step * 2.;
        let rail = 112. + step * 12.;
        let btn_h = 28. + step * 2.;
        let bar_icon = 15. + step * 1.5;
        let tool_icon = 19. + step * 2.5;
        let text = 11.5 + step * 0.5;
        let tile_w = ((rail - 22.) / 2.).floor();
        let swatch = ((rail - 30. - 15.) / 4.).floor().clamp(16., 21.);
        let recent_swatch = ((rail - 30. - 12.) / 5.).floor().clamp(14., 18.);

        // Reserve room for rail padding, section labels, divider, and full color card
        // (active color pill + 2 rows of 4 presets + recent label + 2 rows of 5 recent swatches).
        let color_card_h = 16. + 28. + (2. * swatch + 5.) + 14. + (2. * recent_swatch + 4.) + 24.;
        let rail_overhead = 18. + 28. + 1. + 36. + color_card_h;
        let available = (height - header - sub - bottom - rail_overhead).max(198.);
        let preferred_h = 38. + step * 6.;
        let tile_h = preferred_h.min(((available - 28.) / 6.).floor().max(30.));
        let crop_h = (tile_h - 4.).max(28.);

        Self {
            header,
            sub,
            bottom,
            rail,
            tile_w,
            tile_h,
            crop_h,
            tool_icon,
            bar_icon,
            btn_h,
            swatch,
            recent_swatch,
            text,
        }
    }

    fn top(self) -> f32 {
        self.header + self.sub
    }
}

fn spacer() -> Div {
    div().flex_1()
}

fn pill_group() -> Div {
    div()
        .flex()
        .flex_none()
        .items_center()
        .gap(px(3.))
        .p(px(3.))
        .rounded(px(9.))
        .bg(rgb(BG_PILL))
        .border_1()
        .border_color(rgb(BORDER_PILL))
}

fn pill_sep() -> Div {
    div()
        .mx(px(2.))
        .w(px(1.))
        .h(px(18.))
        .flex_none()
        .bg(rgb(BORDER_PILL))
}

fn bar_sep() -> Div {
    div()
        .mx(px(2.))
        .w(px(1.))
        .h(px(22.))
        .flex_none()
        .bg(rgb(BORDER_ZONE))
}

fn quiet(s: impl Into<SharedString>) -> Div {
    div()
        .text_size(px(12.))
        .text_color(rgb(MUTED))
        .whitespace_nowrap()
        .child(s.into())
}

fn rail_heading(s: impl Into<SharedString>) -> Div {
    div()
        .px(px(3.))
        .text_size(px(10.))
        .line_height(px(13.))
        .font_weight(FontWeight::BOLD)
        .text_color(rgb(SUBTLE))
        .child(s.into())
}

fn rect(r: R, z: f32) -> Div {
    div()
        .absolute()
        .left(px(r.x as f32 * z))
        .top(px(r.y as f32 * z))
        .w(px(r.width as f32 * z))
        .h(px(r.height as f32 * z))
}

fn tool_name(tool: Tool) -> &'static str {
    match tool {
        Select => tr!("view.select"),
        Arrow => tr!("view.arrow"),
        Text | Stamp => tr!("view.text"),
        Rectangle => tr!("view.rectangle"),
        RoundedRectangle => tr!("view.rounded_rectangle"),
        Ellipse => tr!("view.ellipse"),
        Line => tr!("view.line"),
        Pen => tr!("view.pen"),
        Highlight => tr!("view.highlight"),
        Pixelate => tr!("view.pixelate"),
        Crop => tr!("view.crop"),
    }
}

fn color_name(key: &str) -> &'static str {
    match key {
        "view.pink" => tr!("view.pink"),
        "view.orange" => tr!("view.orange"),
        "view.yellow" => tr!("view.yellow"),
        "view.green" => tr!("view.green"),
        "view.blue" => tr!("view.blue"),
        "view.purple" => tr!("view.purple"),
        "view.white" => tr!("view.white"),
        "view.black" => tr!("view.black"),
        _ => "",
    }
}

impl Lab {
    fn refresh(&mut self, w: &mut Window) {
        if !self.dirty {
            return;
        }
        let mut hidden = None;
        if let Some(i) = self.edit.as_ref().and_then(|edit| edit.existing) {
            let mut doc = self.page.doc.clone();
            doc.objects.remove(i);
            hidden = Some(doc);
        }
        let pix = self.page.raster(hidden.as_ref().or(self.preview.as_ref()));
        let (width, height) = (pix.width(), pix.height());
        let mut bytes = pix.take();
        // Keep a premultiplied RGBA copy for O(1) canvas eyedropper and transparent text backdrop.
        self.raster_cache = (width, height, bytes.clone());
        self.raster_version = self.raster_version.wrapping_add(1);
        self.preview_frame = if let Some(prev) = &self.preview {
            let orig_tl = prev.output(self.page.doc.source(P::default()));
            (orig_tl.x as f32, orig_tl.y as f32, width, height)
        } else {
            (0., 0., width, height)
        };
        for c in bytes.as_chunks_mut::<4>().0 {
            c.swap(0, 2)
        }
        let frame = image::Frame::new(image::RgbaImage::from_raw(width, height, bytes).unwrap());
        if let Some(old) = self
            .texture
            .replace(Arc::new(RenderImage::new(vec![frame])))
        {
            let _ = w.drop_image(old);
        }
        self.dirty = false;
    }

    #[cfg(target_os = "macos")]
    fn text_backdrop_rgba(
        &self,
        left: f32,
        top: f32,
        ew: f32,
        eh: f32,
        z: f32,
    ) -> (Vec<u8>, u32, u32) {
        let bw = (ew.round() as u32).clamp(1, 1024);
        let bh = (eh.round() as u32).clamp(1, 1024);
        let (rw, rh, ref src) = self.raster_cache;
        let mut out = vec![0u8; (bw * bh * 4) as usize];
        let stage_r = ((BG_STAGE >> 16) & 255) as u8;
        let stage_g = ((BG_STAGE >> 8) & 255) as u8;
        let stage_b = (BG_STAGE & 255) as u8;
        for y in 0..bh {
            let sy = ((top + y as f32 + 0.5) / z).floor() as i32;
            for x in 0..bw {
                let sx = ((left + x as f32 + 0.5) / z).floor() as i32;
                let dst = ((y * bw + x) * 4) as usize;
                if sx >= 0 && sy >= 0 && (sx as u32) < rw && (sy as u32) < rh {
                    let si = ((sy as u32 * rw + sx as u32) * 4) as usize;
                    let a = src[si + 3] as u16;
                    let inv = 255 - a;
                    out[dst] = (src[si] as u16 + inv).min(255) as u8;
                    out[dst + 1] = (src[si + 1] as u16 + inv).min(255) as u8;
                    out[dst + 2] = (src[si + 2] as u16 + inv).min(255) as u8;
                    out[dst + 3] = 255;
                } else {
                    out[dst] = stage_r;
                    out[dst + 1] = stage_g;
                    out[dst + 2] = stage_b;
                    out[dst + 3] = 255;
                }
            }
        }
        (out, bw, bh)
    }

    pub(crate) fn update_slider_drag(&mut self, position: Point<Pixels>, cx: &mut Context<Self>) {
        let b = self.slider_bounds.get();
        let bw = f32::from(b.size.width);
        if bw <= 1.0 {
            return;
        }
        let t = ((f32::from(position.x - b.origin.x)) / bw).clamp(0.0, 1.0) as f64;
        let tool = if self.edit.is_some() {
            Text
        } else {
            self.selected
                .map(|i| self.page.doc.objects[i].tool)
                .unwrap_or(self.tool)
        };
        match tool {
            Text | Stamp => {
                self.brush.font_size = (12.0 + t * 84.0).round().clamp(4.0, 512.0);
                self.sync_live_text_style(cx);
            }
            Pixelate => {
                self.brush.width = (2.0 + t * 30.0).round().clamp(1.0, 256.0);
            }
            _ => {
                self.brush.width = (1.0 + t * 35.0).round().clamp(1.0, 256.0);
            }
        }
        if let Some(Some((i, _))) = self.slider_drag
            && i < self.page.doc.objects.len()
        {
            let mut copy = self.page.doc.clone();
            copy.objects[i].style = self.brush;
            self.preview = Some(copy);
            self.dirty = true;
        }
        cx.notify();
    }

    fn cmd_disabled(&self, cmd: Cmd) -> bool {
        match cmd {
            Native(N::Settings) => self.session.running(),
            Native(N::Stop) => !self.session.state.can_stop(),
            Native(_) => !self.session.ready || self.session.running(),
            _ if self.session.running() => true,
            Undo => !self.page.can_undo() && !self.replacements.available(true),
            Redo => !self.page.can_redo() && !self.replacements.available(false),
            Quality(n) if n < 0 => self.page.doc.jpeg_quality <= 0.01,
            Quality(_) => self.page.doc.jpeg_quality >= 1.,
            Delete | Layer(_) | Duplicate => self.selected.is_none(),
            _ => false,
        }
    }

    fn cmd_active(&self, cmd: Cmd) -> bool {
        let ink = self.current_ink_rgb();
        match cmd {
            Native(N::Audio) => self.session.audio,
            Pick(t) => self.tool == t,
            Color(c) => c == ink,
            History => self.hint.is_some(),
            Export(jpeg) => jpeg == self.export_jpeg,
            Fill => self.brush.filled,
            Lock => self.lock,
            _ => false,
        }
    }

    fn cmd_shortcut(&self, cmd: Cmd) -> Option<String> {
        let prefs = &self.session.prefs;
        if self.edit.is_some() && cmd == Commit && !prefs.hide_shortcuts {
            return Some(
                if cfg!(windows) {
                    "Ctrl+Enter"
                } else {
                    tr!("key.finish_text")
                }
                .into(),
            );
        }
        let lookup = if cmd == Export(self.export_jpeg) {
            ExportCurrent
        } else {
            cmd
        };
        prefs.hint(lookup)
    }

    fn icon_button(
        &self,
        id: impl Into<SharedString>,
        kind: Icon,
        tip_label: impl Into<SharedString>,
        cmd: Cmd,
        tone: IconTone,
        cx: &Context<Self>,
    ) -> Stateful<Div> {
        let active = self.cmd_active(cmd);
        let disabled = self.cmd_disabled(cmd);
        let shortcut = self.cmd_shortcut(cmd).map(SharedString::from);
        let emphasis = tone == IconTone::Primary;
        let danger = tone == IconTone::Danger;
        let bg = if active {
            BG_ACTIVE
        } else if emphasis {
            BG_CAPTURE_PRIMARY
        } else {
            BG_PILL
        };
        let border = if active {
            BORDER_ACTIVE
        } else if emphasis {
            0x3e78be
        } else {
            BG_PILL
        };
        let fg = if active || emphasis {
            0xffffff
        } else if danger {
            DANGER_FG
        } else {
            ICON_FG
        };
        let w = self.layout.btn_h + 4.;
        let h = self.layout.btn_h;

        div()
            .id(id.into())
            .relative()
            .flex()
            .items_center()
            .justify_center()
            .flex_none()
            .w(px(w))
            .h(px(h))
            .rounded(px(6.))
            .bg(rgb(bg))
            .border_1()
            .border_color(rgb(border))
            .when(disabled, |d| d.opacity(0.36))
            .when(!disabled, |d| {
                d.cursor_pointer()
                    .hover(move |v| {
                        v.bg(rgb(if active {
                            BG_ACTIVE
                        } else if emphasis {
                            0x2d62a3
                        } else {
                            BG_TILE_HOVER
                        }))
                        .border_color(rgb(if danger {
                            DANGER_FG
                        } else {
                            BLUE
                        }))
                    })
                    .active(|v| v.opacity(0.7))
                    .on_mouse_down(
                        MouseButton::Left,
                        cx.listener(move |s, _, w, cx| s.run(cmd, w, cx)),
                    )
            })
            .tooltip(make_tooltip(tip_label, shortcut))
            .child(icon(kind, self.layout.bar_icon, fg))
    }

    fn text_button(
        &self,
        id: impl Into<SharedString>,
        label: &'static str,
        cmd: Cmd,
        primary: bool,
        cx: &Context<Self>,
    ) -> Stateful<Div> {
        let active = self.cmd_active(cmd);
        let disabled = self.cmd_disabled(cmd);
        let shortcut = self.cmd_shortcut(cmd).map(SharedString::from);
        let stop = cmd == Native(N::Stop);
        let bg = if stop {
            BG_STOP
        } else if primary {
            CTA_BG
        } else if active {
            BG_ACTIVE
        } else {
            BG_BTN
        };
        let border = if stop {
            0xe86173
        } else if primary {
            0x82c2ff
        } else if active {
            BORDER_ACTIVE
        } else {
            0x343d4c
        };
        let fg = if primary { CTA_TEXT } else { TEXT };

        div()
            .id(id.into())
            .flex()
            .items_center()
            .justify_center()
            .gap(px(5.))
            .flex_none()
            .h(px(self.layout.btn_h))
            .px(px(10.))
            .rounded(px(7.))
            .bg(rgb(bg))
            .border_1()
            .border_color(rgb(border))
            .text_size(px(self.layout.text))
            .font_weight(if primary || stop {
                FontWeight::BOLD
            } else {
                FontWeight::MEDIUM
            })
            .text_color(rgb(fg))
            .whitespace_nowrap()
            .when(disabled, |d| d.opacity(0.38))
            .when(!disabled, |d| {
                d.cursor_pointer()
                    .hover(move |v| {
                        v.bg(rgb(if primary {
                            0x6ab4ff
                        } else if stop {
                            0xe0485d
                        } else {
                            BG_TILE_HOVER
                        }))
                        .border_color(rgb(if stop {
                            0xff8c9b
                        } else {
                            BLUE
                        }))
                    })
                    .active(|v| v.opacity(0.72))
                    .on_mouse_down(
                        MouseButton::Left,
                        cx.listener(move |s, _, w, cx| s.run(cmd, w, cx)),
                    )
            })
            .tooltip(make_tooltip(label, shortcut))
            .child(label)
    }

    fn tool_tile(&self, tool: Tool, cx: &Context<Self>) -> Stateful<Div> {
        let active = self.tool == tool;
        let disabled = self.session.running();
        let crop = tool == Crop;
        let key = self.session.prefs.hint(Pick(tool));
        let tip_key = key.clone().map(SharedString::from);
        let ui = self.layout;

        div()
            .id(SharedString::from(format!("tool-{tool:?}")))
            .relative()
            .flex()
            .items_center()
            .justify_center()
            .flex_none()
            .w(px(if crop { ui.rail - 16. } else { ui.tile_w }))
            .h(px(if crop { ui.crop_h } else { ui.tile_h }))
            .rounded(px(9.))
            .bg(rgb(if active { BG_ACTIVE } else { BG_TILE }))
            .border_1()
            .border_color(rgb(if active { BORDER_ACTIVE } else { BORDER_TILE }))
            .when(disabled, |d| d.opacity(0.4))
            .when(!disabled, |d| {
                d.cursor_pointer()
                    .hover(move |v| {
                        v.bg(rgb(if active { BG_ACTIVE } else { BG_TILE_HOVER }))
                            .border_color(rgb(if active { BORDER_ACTIVE } else { 0x516178 }))
                    })
                    .active(|v| v.opacity(0.72))
                    .on_mouse_down(
                        MouseButton::Left,
                        cx.listener(move |s, _, w, cx| s.run(Pick(tool), w, cx)),
                    )
            })
            .tooltip(make_tooltip(tool_name(tool), tip_key))
            .child(icon(
                Icon::from(tool),
                if crop {
                    ui.tool_icon - 1.
                } else {
                    ui.tool_icon
                },
                if active { 0xffffff } else { ICON_FG },
            ))
            // Tiny bottom-right shortcut letter when shortcut hints are enabled
            .when_some(key, |d, k| {
                let compact = if k.chars().count() <= 3 {
                    k
                } else {
                    k.chars().last().map(|c| c.to_string()).unwrap_or(k)
                };
                d.child(
                    div()
                        .absolute()
                        .right(px(4.))
                        .bottom(px(2.))
                        .text_size(px(8.5))
                        .line_height(px(10.))
                        .font_weight(FontWeight::BOLD)
                        .text_color(rgba(if active { 0xffffffd8 } else { 0xbeccd88c }))
                        .child(compact),
                )
            })
    }

    fn swatch_dot(
        &self,
        id: impl Into<SharedString>,
        color: u32,
        size: f32,
        tip: impl Into<SharedString>,
        cx: &Context<Self>,
    ) -> Stateful<Div> {
        let active = self.current_ink_rgb() == color;
        let disabled = self.session.running();
        let dark_swatch = color == 0x090b0f || color == 0x000000;

        div()
            .id(id.into())
            .flex_none()
            .size(px(size))
            .rounded_full()
            .bg(rgb(color))
            .border_2()
            .border_color(rgb(if active {
                0xffffff
            } else if dark_swatch {
                0x4a5568
            } else {
                BG_CARD
            }))
            .when(disabled, |d| d.opacity(0.4))
            .when(!disabled, |d| {
                d.cursor_pointer()
                    .hover(|v| v.border_color(rgb(BLUE)))
                    .active(|v| v.opacity(0.75))
                    .on_mouse_down(
                        MouseButton::Left,
                        cx.listener(move |s, _, w, cx| s.run(Color(color), w, cx)),
                    )
            })
            .tooltip(make_tooltip(tip, None))
    }

    // ZONE 1: Primary Command Bar
    fn top_bar(&self, cx: &Context<Self>) -> Div {
        let ui = self.layout;
        let row = div()
            .flex()
            .flex_none()
            .items_center()
            .h(px(ui.header))
            .px(px(10.))
            .gap(px(8.))
            .bg(rgb(BG_TOP))
            .border_b_1()
            .border_color(rgb(BORDER_ZONE));

        if self.session.running() {
            let label = match self.session.state {
                State::Recording(start) => {
                    let secs = start.elapsed().as_secs();
                    tr_format!(
                        "view.recording",
                        secs / 60,
                        secs % 60,
                        if self.session.audio {
                            tr!("view.audio")
                        } else {
                            tr!("view.muted")
                        }
                    )
                }
                #[cfg(windows)]
                State::Starting => tr!("session.preparing").into(),
                State::Saving => tr!("view.saving").into(),
                State::Selecting if self.session.prefs.hide_shortcuts => {
                    tr!("session.select_region").into()
                }
                State::Selecting => tr!("session.select_region_keys").into(),
                _ if self.session.prefs.hide_shortcuts => tr!("session.preparing").into(),
                _ => tr!("session.preparing_keys").into(),
            };
            return row
                .bg(rgb(BG_RECORD_BAR))
                .child(spacer())
                .child(
                    div()
                        .text_size(px(ui.text + 0.5))
                        .font_weight(FontWeight::BOLD)
                        .text_color(rgb(0xff9aa6))
                        .child(label),
                )
                .when(self.session.state.can_stop(), |d| {
                    let stop_key = self.cmd_shortcut(Native(N::Stop));
                    d.child(
                        self.text_button(
                            "btn-stop-rec",
                            tr!("view.stop"),
                            Native(N::Stop),
                            false,
                            cx,
                        )
                        .when_some(stop_key, |b, k| {
                            b.child(
                                div()
                                    .text_size(px(10.))
                                    .px(px(4.))
                                    .rounded(px(4.))
                                    .bg(rgba(0xffffff28))
                                    .text_color(white())
                                    .child(k),
                            )
                        }),
                    )
                })
                .child(spacer());
        }

        // Left: File & History icon pills
        let history_btn = self
            .icon_button(
                "btn-history",
                Icon::History,
                tr!("view.history"),
                History,
                IconTone::Normal,
                cx,
            )
            .when(self.hint.is_some(), |b| {
                b.child(
                    div()
                        .absolute()
                        .top(px(3.))
                        .right(px(3.))
                        .size(px(6.))
                        .rounded_full()
                        .bg(rgb(CTA_BG))
                        .border_1()
                        .border_color(rgb(BG_PILL)),
                )
            })
            .with_animation(
                ("restore-hint", self.hint.unwrap_or(0)),
                Animation::new(Duration::from_millis(820)),
                {
                    let pulse = self.hint.is_some() && !cx.reduce_motion();
                    move |button, t| {
                        if pulse {
                            button.opacity(1. - 0.42 * (t * std::f32::consts::TAU).sin().powi(2))
                        } else {
                            button
                        }
                    }
                },
            );

        let file_pill = pill_group()
            .child(self.icon_button(
                "btn-new",
                Icon::NewFile,
                tr!("view.new"),
                New,
                IconTone::Normal,
                cx,
            ))
            .child(self.icon_button(
                "btn-open",
                Icon::OpenFolder,
                tr!("view.open"),
                Open,
                IconTone::Normal,
                cx,
            ))
            .child(self.icon_button(
                "btn-paste",
                Icon::PasteImage,
                tr!("view.paste_image"),
                PasteImage,
                IconTone::Normal,
                cx,
            ))
            .child(history_btn)
            .child(self.icon_button(
                "btn-save",
                Icon::Save,
                tr!("view.save_project"),
                Save,
                IconTone::Normal,
                cx,
            ));

        let undo_pill = pill_group()
            .child(self.icon_button(
                "btn-undo",
                Icon::Undo,
                tr!("view.undo_short"),
                Undo,
                IconTone::Normal,
                cx,
            ))
            .child(self.icon_button(
                "btn-redo",
                Icon::Redo,
                tr!("view.redo_short"),
                Redo,
                IconTone::Normal,
                cx,
            ));

        // Center: Capture & Record Hub
        let center_hub = if !self.session.ready {
            div()
                .flex()
                .items_center()
                .child(quiet(tr!("view.offline")))
        } else {
            let rec_disabled = self.cmd_disabled(Native(N::Record));
            let record_btn = div()
                .id("btn-record")
                .flex()
                .items_center()
                .justify_center()
                .gap(px(6.))
                .h(px(ui.btn_h))
                .px(px(10.))
                .rounded(px(6.))
                .bg(rgb(0x2a2229))
                .border_1()
                .border_color(rgb(0x4d303a))
                .text_size(px(ui.text))
                .font_weight(FontWeight::MEDIUM)
                .text_color(rgb(0xf7d8dd))
                .whitespace_nowrap()
                .when(rec_disabled, |d| d.opacity(0.38))
                .when(!rec_disabled, |d| {
                    d.cursor_pointer()
                        .hover(|v| v.bg(rgb(0x3a2630)).border_color(rgb(0xf25767)))
                        .active(|v| v.opacity(0.7))
                        .on_mouse_down(
                            MouseButton::Left,
                            cx.listener(|s, _, w, cx| s.run(Native(N::Record), w, cx)),
                        )
                })
                .tooltip(make_tooltip(tr!("view.record"), None))
                .child(div().size(px(8.)).rounded_full().bg(rgb(0xf25767)))
                .child(tr!("view.record_short"));

            pill_group()
                .child(self.icon_button(
                    "btn-cap-region",
                    Icon::Region,
                    tr!("view.region"),
                    Native(N::Shot("region", false)),
                    IconTone::Primary,
                    cx,
                ))
                .child(self.icon_button(
                    "btn-cap-display",
                    Icon::Display,
                    tr!("view.display"),
                    Native(N::Shot("display", false)),
                    IconTone::Normal,
                    cx,
                ))
                .child(self.icon_button(
                    "btn-cap-window",
                    Icon::Window,
                    tr!("view.window"),
                    Native(N::Shot("window", false)),
                    IconTone::Normal,
                    cx,
                ))
                .child(pill_sep())
                .child(
                    self.icon_button(
                        "btn-cap-copy",
                        Icon::RegionCopy,
                        tr!("view.capture_copy"),
                        Native(N::Shot("region", true)),
                        IconTone::Normal,
                        cx,
                    )
                    .bg(rgb(0x232a35))
                    .border_color(rgb(0x364152)),
                )
                .child(pill_sep())
                .child(record_btn)
                .child(self.icon_button(
                    "btn-audio",
                    if self.session.audio {
                        Icon::AudioOn
                    } else {
                        Icon::AudioOff
                    },
                    if self.session.audio {
                        tr!("view.audio_on")
                    } else {
                        tr!("view.audio_off")
                    },
                    Native(N::Audio),
                    IconTone::Normal,
                    cx,
                ))
                .when(self.session.denied, |p| {
                    p.child(pill_sep()).child(self.text_button(
                        "btn-perm",
                        tr!("view.permissions"),
                        Native(N::Privacy),
                        false,
                        cx,
                    ))
                })
                .when(self.session.saved.is_some(), |p| {
                    p.child(pill_sep()).child(self.text_button(
                        "btn-reveal",
                        tr!("view.reveal"),
                        Native(N::Reveal),
                        false,
                        cx,
                    ))
                })
        };

        // Right: Format Segmented Pill + Quality + Primary Copy CTA + Settings
        let fmt_btn = |id: &'static str, label: &'static str, jpeg: bool| {
            let active = self.export_jpeg == jpeg;
            let disabled = self.cmd_disabled(Export(jpeg));
            let key = self.cmd_shortcut(Export(jpeg)).map(SharedString::from);
            div()
                .id(id)
                .flex()
                .items_center()
                .justify_center()
                .h(px(ui.btn_h - 2.))
                .px(px(9.))
                .rounded(px(6.))
                .text_size(px(ui.text - 0.5))
                .font_weight(FontWeight::SEMIBOLD)
                .bg(rgb(if active { 0x254873 } else { BG_PILL }))
                .border_1()
                .border_color(rgb(if active { BLUE } else { BG_PILL }))
                .text_color(rgb(if active { 0xffffff } else { MUTED }))
                .when(disabled, |d| d.opacity(0.4))
                .when(!disabled, |d| {
                    d.cursor_pointer()
                        .hover(move |v| {
                            v.bg(rgb(if active { 0x254873 } else { BG_TILE_HOVER }))
                                .text_color(white())
                        })
                        .on_mouse_down(
                            MouseButton::Left,
                            cx.listener(move |s, _, w, cx| s.run(Export(jpeg), w, cx)),
                        )
                })
                .tooltip(make_tooltip(label, key))
                .child(label)
        };

        let mini_step = |id: &'static str, label: &'static str, cmd: Cmd| {
            let disabled = self.cmd_disabled(cmd);
            div()
                .id(id)
                .flex()
                .items_center()
                .justify_center()
                .size(px(ui.btn_h - 4.))
                .rounded(px(5.))
                .bg(rgb(0x242a35))
                .text_size(px(13.))
                .font_weight(FontWeight::BOLD)
                .text_color(rgb(ICON_FG))
                .when(disabled, |d| d.opacity(0.35))
                .when(!disabled, |d| {
                    d.cursor_pointer()
                        .hover(|v| v.bg(rgb(BG_TILE_HOVER)).text_color(white()))
                        .active(|v| v.opacity(0.7))
                        .on_mouse_down(
                            MouseButton::Left,
                            cx.listener(move |s, _, w, cx| s.run(cmd, w, cx)),
                        )
                })
                .child(label)
        };

        let quality_pill = pill_group()
            .id("quality-pill")
            .when(!self.export_jpeg, |d| d.opacity(0.48))
            .child(mini_step("q-down", tr!("view.minus"), Quality(-5)))
            .child(
                div()
                    .w(px(38.))
                    .text_center()
                    .text_size(px(ui.text - 0.5))
                    .font_weight(FontWeight::MEDIUM)
                    .text_color(rgb(0xdce5f2))
                    .child(format!(
                        tr!("view.percent"),
                        self.page.doc.jpeg_quality * 100.
                    )),
            )
            .child(mini_step("q-up", tr!("view.plus"), Quality(5)))
            .tooltip(make_tooltip(tr!("view.quality"), None));

        let copy_cta = {
            let disabled = self.cmd_disabled(Copy);
            let key = self.cmd_shortcut(Copy).map(SharedString::from);
            div()
                .id("btn-copy-cta")
                .flex()
                .items_center()
                .justify_center()
                .gap(px(6.))
                .flex_none()
                .h(px(ui.btn_h + 2.))
                .px(px(12.))
                .rounded(px(8.))
                .bg(rgb(CTA_BG))
                .border_1()
                .border_color(rgb(0x82c2ff))
                .text_size(px(ui.text))
                .font_weight(FontWeight::BOLD)
                .text_color(rgb(CTA_TEXT))
                .whitespace_nowrap()
                .when(disabled, |d| d.opacity(0.4))
                .when(!disabled, |d| {
                    d.cursor_pointer()
                        .hover(|v| v.bg(rgb(0x6ab4ff)))
                        .active(|v| v.opacity(0.75))
                        .on_mouse_down(
                            MouseButton::Left,
                            cx.listener(|s, _, w, cx| s.run(Copy, w, cx)),
                        )
                })
                .tooltip(make_tooltip(tr!("view.copy_image"), key))
                .child(icon(Icon::Copy, ui.bar_icon - 1., CTA_TEXT))
                .child(tr!("view.copy_image"))
        };

        row.child(file_pill)
            .child(undo_pill)
            .child(spacer())
            .child(center_hub)
            .child(spacer())
            .child(
                pill_group()
                    .child(fmt_btn("fmt-png", tr!("view.png"), false))
                    .child(fmt_btn("fmt-jpg", tr!("view.jpeg"), true)),
            )
            .child(quality_pill)
            .child(copy_cta)
            .child(bar_sep())
            .child(pill_group().child(self.icon_button(
                "btn-settings",
                Icon::Settings,
                tr!("view.settings"),
                Native(N::Settings),
                IconTone::Normal,
                cx,
            )))
    }

    // ZONE 2: Contextual Properties & Image Transform Strip
    fn context_bar(&self, cx: &Context<Self>) -> Div {
        let ui = self.layout;
        let d = &self.page.doc;
        let base = div()
            .flex()
            .flex_none()
            .items_center()
            .h(px(ui.sub))
            .px(px(10.))
            .gap(px(8.))
            .bg(rgb(BG_SUB))
            .border_b_1()
            .border_color(rgb(BORDER_ZONE));

        // Active Eyedropper mode
        if self.picker.eyedropper {
            let preview = self.picker.hover_color.unwrap_or_else(|| self.picker.rgb());
            return base
                .bg(rgb(BG_CONTEXT_MODE))
                .child(icon(Icon::Eyedropper, 15., BLUE))
                .child(
                    div()
                        .size(px(16.))
                        .rounded_full()
                        .bg(rgb(preview))
                        .border_1()
                        .border_color(white()),
                )
                .child(
                    div()
                        .text_size(px(12.))
                        .font_weight(FontWeight::BOLD)
                        .text_color(rgb(0xeef2f8))
                        .child(format_hex(preview)),
                )
                .child(quiet(tr!("view.eyedropper_help")))
                .child(spacer())
                .child(
                    div()
                        .id("eyedropper-cancel")
                        .h(px(ui.btn_h - 2.))
                        .px(px(10.))
                        .rounded(px(6.))
                        .bg(rgb(BG_BTN))
                        .border_1()
                        .border_color(rgb(0x343d4c))
                        .flex()
                        .items_center()
                        .text_size(px(ui.text))
                        .cursor_pointer()
                        .hover(|v| v.bg(rgb(BG_TILE_HOVER)))
                        .on_mouse_down(
                            MouseButton::Left,
                            cx.listener(|s, _, _, cx| {
                                s.picker.eyedropper = false;
                                s.picker.hover_color = None;
                                s.note(tr!("main.cancelled"));
                                cx.notify();
                            }),
                        )
                        .child(tr!("main.cancel")),
                );
        }

        // Size input mode
        if let Some(input) = &self.size_input {
            return base
                .bg(rgb(BG_CONTEXT_MODE))
                .child(quiet(if self.crop.is_some() {
                    tr!("view.crop_range")
                } else {
                    tr!("view.output_size")
                }))
                .child(div().w(px(210.)).child(input.clone()))
                .when(self.crop.is_none(), |r| {
                    r.child(self.text_button("btn-lock", tr!("view.lock_ratio"), Lock, false, cx))
                        .child(quiet(if self.lock {
                            tr!("view.lock_help")
                        } else {
                            tr!("view.size_help")
                        }))
                })
                .child(spacer())
                .child(self.text_button("btn-size-cancel", tr!("main.cancel"), Cancel, false, cx))
                .child(self.text_button("btn-size-apply", tr!("view.apply"), Commit, true, cx));
        }

        // Crop confirmation mode
        if let Some(r) = self.crop {
            let mut preview = d.clone();
            preview.trim(r);
            return base
                .bg(rgb(BG_CONTEXT_MODE))
                .child(
                    div()
                        .text_size(px(ui.text))
                        .font_weight(FontWeight::BOLD)
                        .text_color(rgb(0x8bc4ff))
                        .child(tr_format!(
                            "view.crop_size",
                            preview.output_width,
                            preview.output_height
                        )),
                )
                .child(self.text_button("btn-crop-size", tr!("view.enter_size"), Size, false, cx))
                .child(spacer())
                .child(self.text_button("btn-crop-cancel", tr!("main.cancel"), Cancel, false, cx))
                .child(self.text_button(
                    "btn-crop-apply",
                    tr!("view.apply_crop"),
                    Commit,
                    true,
                    cx,
                ));
        }

        // Text edit mode (keeps live font-size controls accessible while typing)
        if self.edit.is_some() {
            let ink = self.current_ink_rgb();
            let slider_frac = ((self.brush.font_size - 12.) / 84.).clamp(0., 1.) as f32;
            let slider_bounds = self.slider_bounds.clone();
            let slider_w = 82.0f32;
            let thumb_x = (slider_frac * slider_w).clamp(0., slider_w);
            let step_btn = |id: &'static str, label: &'static str, cmd: Cmd| {
                div()
                    .id(id)
                    .flex()
                    .items_center()
                    .justify_center()
                    .size(px(22.))
                    .rounded(px(5.))
                    .bg(rgb(0x242a35))
                    .text_size(px(13.))
                    .font_weight(FontWeight::BOLD)
                    .text_color(rgb(ICON_FG))
                    .cursor_pointer()
                    .hover(|v| v.bg(rgb(BG_TILE_HOVER)).text_color(white()))
                    .on_mouse_down(
                        MouseButton::Left,
                        cx.listener(move |s, _, w, cx| s.run(cmd, w, cx)),
                    )
                    .child(label)
            };
            return base
                .bg(rgb(BG_CONTEXT_MODE))
                .child(
                    div()
                        .text_size(px(ui.text))
                        .font_weight(FontWeight::BOLD)
                        .text_color(rgb(0x8bc4ff))
                        .child(tr!("view.text_edit")),
                )
                .child(bar_sep())
                .child(
                    div()
                        .size(px(14.))
                        .rounded_full()
                        .bg(rgb(ink))
                        .border_1()
                        .border_color(white()),
                )
                .child(quiet(tr!("view.font_size_label")))
                .child(
                    div()
                        .flex()
                        .items_center()
                        .gap(px(2.))
                        .p(px(2.))
                        .rounded(px(7.))
                        .bg(rgb(0x12161d))
                        .border_1()
                        .border_color(rgb(0x2a3240))
                        .child(step_btn("tw-down", tr!("view.minus"), Weight(-1)))
                        .child(
                            div()
                                .min_w(px(28.))
                                .text_center()
                                .text_size(px(12.))
                                .font_weight(FontWeight::SEMIBOLD)
                                .text_color(rgb(TEXT))
                                .child(format!("{:.0}", self.brush.font_size)),
                        )
                        .child(step_btn("tw-up", tr!("view.plus"), Weight(1))),
                )
                .child(
                    div()
                        .id("text-prop-slider")
                        .relative()
                        .w(px(slider_w))
                        .h(px(18.))
                        .flex()
                        .items_center()
                        .cursor_pointer()
                        .on_mouse_down(
                            MouseButton::Left,
                            cx.listener(|s, e: &MouseDownEvent, _, cx| {
                                s.slider_drag = Some(None);
                                s.update_slider_drag(e.position, cx);
                            }),
                        )
                        .child(
                            div()
                                .w_full()
                                .h(px(4.))
                                .rounded_full()
                                .bg(rgb(0x28303e))
                                .overflow_hidden()
                                .child(
                                    canvas(move |b, _, _| slider_bounds.set(b), |_, _, _, _| ())
                                        .size_full(),
                                ),
                        )
                        .child(
                            div()
                                .absolute()
                                .left(px(0.))
                                .top(px(7.))
                                .w(px(thumb_x))
                                .h(px(4.))
                                .rounded_full()
                                .bg(rgb(BLUE)),
                        )
                        .child(
                            div()
                                .absolute()
                                .left(px((thumb_x - 6.).clamp(0., slider_w - 12.)))
                                .top(px(3.))
                                .size(px(12.))
                                .rounded_full()
                                .bg(white())
                                .border_2()
                                .border_color(rgb(BLUE)),
                        ),
                )
                .child(spacer())
                .child(self.text_button("btn-txt-cancel", tr!("main.cancel"), Cancel, false, cx))
                .child(self.text_button("btn-txt-done", tr!("view.done"), Commit, true, cx));
        }

        let tool = self
            .selected
            .map(|i| d.objects[i].tool)
            .unwrap_or(self.tool);
        let ink = self.current_ink_rgb();

        let (prop_label, prop_val, slider_frac) = match tool {
            Text | Stamp => (
                tr!("view.font_size_label"),
                format!("{:.0}", self.brush.font_size),
                ((self.brush.font_size - 12.) / 84.).clamp(0., 1.) as f32,
            ),
            Pixelate => (
                tr!("view.strength_label"),
                format!("{:.0}", self.brush.width * 2.),
                ((self.brush.width - 2.) / 30.).clamp(0., 1.) as f32,
            ),
            Highlight => (
                tr!("view.pen_width_label"),
                format!("{:.0}", self.brush.width * 4.),
                ((self.brush.width - 1.) / 35.).clamp(0., 1.) as f32,
            ),
            _ => (
                tr!("view.line_width_label"),
                format!("{:.0}", self.brush.width),
                ((self.brush.width - 1.) / 35.).clamp(0., 1.) as f32,
            ),
        };

        let slider_bounds = self.slider_bounds.clone();
        let slider_w = 82.0f32;
        let thumb_x = (slider_frac * slider_w).clamp(0., slider_w);

        let step_btn = |id: &'static str, label: &'static str, cmd: Cmd| {
            let disabled = self.cmd_disabled(cmd);
            div()
                .id(id)
                .flex()
                .items_center()
                .justify_center()
                .size(px(22.))
                .rounded(px(5.))
                .bg(rgb(0x242a35))
                .text_size(px(13.))
                .font_weight(FontWeight::BOLD)
                .text_color(rgb(ICON_FG))
                .when(disabled, |d| d.opacity(0.35))
                .when(!disabled, |d| {
                    d.cursor_pointer()
                        .hover(|v| v.bg(rgb(BG_TILE_HOVER)).text_color(white()))
                        .active(|v| v.opacity(0.7))
                        .on_mouse_down(
                            MouseButton::Left,
                            cx.listener(move |s, _, w, cx| s.run(cmd, w, cx)),
                        )
                })
                .child(label)
        };

        base
            // Selected badge
            .when(self.selected.is_some(), |r| {
                r.child(
                    div()
                        .px(px(8.))
                        .py(px(3.))
                        .rounded(px(6.))
                        .bg(rgba(0x5ea9ff20))
                        .border_1()
                        .border_color(rgba(0x5ea9ff48))
                        .text_size(px(11.5))
                        .font_weight(FontWeight::SEMIBOLD)
                        .text_color(rgb(0x8fc4ff))
                        .whitespace_nowrap()
                        .child(tr_format!("view.selected_badge", tool_name(tool))),
                )
            })
            // Tool width / font size / strength controls + draggable mini slider
            .when(!matches!(tool, Select | Crop), |r| {
                let dot_sz = (6. + slider_frac * 8.).clamp(6., 14.);
                r.child(
                    div()
                        .flex()
                        .items_center()
                        .gap(px(7.))
                        .child(
                            div()
                                .size(px(20.))
                                .rounded_full()
                                .bg(rgb(0x10141a))
                                .border_1()
                                .border_color(rgb(BORDER_PILL))
                                .flex()
                                .items_center()
                                .justify_center()
                                .child(
                                    div()
                                        .size(px(dot_sz))
                                        .when(tool == Pixelate, |d| {
                                            d.rounded(px(2.)).bg(rgb(MUTED))
                                        })
                                        .when(tool != Pixelate, |d| d.rounded_full().bg(rgb(ink))),
                                ),
                        )
                        .child(quiet(prop_label))
                        .child(
                            div()
                                .flex()
                                .items_center()
                                .gap(px(2.))
                                .p(px(2.))
                                .rounded(px(7.))
                                .bg(rgb(0x12161d))
                                .border_1()
                                .border_color(rgb(0x2a3240))
                                .child(step_btn("w-down", tr!("view.minus"), Weight(-1)))
                                .child(
                                    div()
                                        .min_w(px(28.))
                                        .text_center()
                                        .text_size(px(12.))
                                        .font_weight(FontWeight::SEMIBOLD)
                                        .text_color(rgb(TEXT))
                                        .child(prop_val),
                                )
                                .child(step_btn("w-up", tr!("view.plus"), Weight(1))),
                        )
                        .child(
                            div()
                                .id("prop-slider")
                                .relative()
                                .w(px(slider_w))
                                .h(px(18.))
                                .flex()
                                .items_center()
                                .cursor_pointer()
                                .on_mouse_down(
                                    MouseButton::Left,
                                    cx.listener(|s, e: &MouseDownEvent, _, cx| {
                                        if s.session.running() {
                                            return;
                                        }
                                        let orig =
                                            s.selected.map(|i| (i, s.page.doc.objects[i].style));
                                        s.slider_drag = Some(orig);
                                        s.update_slider_drag(e.position, cx);
                                    }),
                                )
                                .child(
                                    div()
                                        .w_full()
                                        .h(px(4.))
                                        .rounded_full()
                                        .bg(rgb(0x28303e))
                                        .overflow_hidden()
                                        .child(
                                            canvas(
                                                move |b, _, _| slider_bounds.set(b),
                                                |_, _, _, _| (),
                                            )
                                            .size_full(),
                                        ),
                                )
                                .child(
                                    div()
                                        .absolute()
                                        .left(px(0.))
                                        .top(px(7.))
                                        .w(px(thumb_x))
                                        .h(px(4.))
                                        .rounded_full()
                                        .bg(rgb(BLUE)),
                                )
                                .child(
                                    div()
                                        .absolute()
                                        .left(px((thumb_x - 6.).clamp(0., slider_w - 12.)))
                                        .top(px(3.))
                                        .size(px(12.))
                                        .rounded_full()
                                        .bg(white())
                                        .border_2()
                                        .border_color(rgb(BLUE)),
                                ),
                        ),
                )
            })
            // Fill toggle for shapes (icon-only)
            .when(
                matches!(tool, Rectangle | RoundedRectangle | Ellipse),
                |r| {
                    r.child(pill_group().child(self.icon_button(
                        "btn-fill",
                        if self.brush.filled {
                            Icon::FillSolid
                        } else {
                            Icon::FillHollow
                        },
                        tr!("view.fill"),
                        Fill,
                        IconTone::Normal,
                        cx,
                    )))
                },
            )
            // Selected object contextual icon actions
            .when(self.selected.is_some(), |r| {
                r.child(bar_sep()).child(
                    pill_group()
                        .child(self.icon_button(
                            "btn-dup",
                            Icon::Duplicate,
                            tr!("view.duplicate"),
                            Duplicate,
                            IconTone::Normal,
                            cx,
                        ))
                        .child(self.icon_button(
                            "btn-front",
                            Icon::BringFront,
                            tr!("view.bring_front"),
                            Layer(true),
                            IconTone::Normal,
                            cx,
                        ))
                        .child(self.icon_button(
                            "btn-back",
                            Icon::SendBack,
                            tr!("view.send_back"),
                            Layer(false),
                            IconTone::Normal,
                            cx,
                        ))
                        .child(pill_sep())
                        .child(self.icon_button(
                            "btn-del",
                            Icon::Delete,
                            tr!("view.delete"),
                            Delete,
                            IconTone::Danger,
                            cx,
                        )),
                )
            })
            .child(spacer())
            // Right: Image Transform icon cluster
            .child(
                pill_group()
                    .child(self.icon_button(
                        "btn-rot-l",
                        Icon::RotateLeft,
                        tr!("view.rotate_left_tip"),
                        Rotate(3),
                        IconTone::Normal,
                        cx,
                    ))
                    .child(self.icon_button(
                        "btn-rot-r",
                        Icon::RotateRight,
                        tr!("view.rotate_right_tip"),
                        Rotate(1),
                        IconTone::Normal,
                        cx,
                    ))
                    .child(self.icon_button(
                        "btn-rot-180",
                        Icon::Rotate180,
                        tr!("view.rotate_half_tip"),
                        Rotate(2),
                        IconTone::Normal,
                        cx,
                    ))
                    .child(pill_sep())
                    .child(self.icon_button(
                        "btn-resize",
                        Icon::Resize,
                        tr!("view.resize"),
                        Size,
                        IconTone::Normal,
                        cx,
                    )),
            )
    }

    // ZONE 3: Left Tool & Color Rail
    fn tools(&self, cx: &Context<Self>) -> impl IntoElement {
        let ui = self.layout;
        let tools = [
            Select,
            Arrow,
            Text,
            Rectangle,
            RoundedRectangle,
            Ellipse,
            Line,
            Pen,
            Highlight,
            Pixelate,
            Crop,
        ];
        let grid = div()
            .flex()
            .flex_wrap()
            .flex_none()
            .gap(px(5.))
            .w_full()
            .children(tools.map(|t| self.tool_tile(t, cx)));

        let animate = !cx.reduce_motion();
        let active_rgb = self.current_ink_rgb();
        let wheel_img = rainbow_wheel_image();

        let custom_trigger = div()
            .id("btn-custom-color")
            .h(px(28.))
            .px(px(6.))
            .rounded(px(7.))
            .bg(rgb(if self.picker.open { 0x24344b } else { 0x202632 }))
            .border_1()
            .border_color(rgb(if self.picker.open { BLUE } else { 0x353f50 }))
            .flex()
            .items_center()
            .gap(px(4.))
            .cursor_pointer()
            .hover(|d| d.border_color(rgb(BLUE)).bg(rgb(0x273245)))
            .active(|d| d.opacity(0.75))
            .tooltip(make_tooltip(tr!("view.custom_color"), None))
            .on_mouse_down(
                MouseButton::Left,
                cx.listener(|s, _, w, cx| {
                    cx.stop_propagation();
                    s.toggle_color_picker(w, cx);
                }),
            )
            .child(
                div()
                    .size(px(14.))
                    .flex_none()
                    .rounded_full()
                    .bg(rgb(active_rgb))
                    .border_1()
                    .border_color(rgba(0xffffffd8)),
            )
            .child(
                div()
                    .flex_1()
                    .min_w_0()
                    .overflow_hidden()
                    .text_size(px(9.5))
                    .font_weight(FontWeight::SEMIBOLD)
                    .text_color(rgb(0xdce5f2))
                    .whitespace_nowrap()
                    .child(format_hex(active_rgb)),
            )
            .child(
                canvas(
                    |_, _, _| (),
                    move |b, _, w, _| {
                        let _ = w.paint_image(b, b, Default::default(), wheel_img, 0, false);
                    },
                )
                .size(px(15.))
                .flex_none(),
            );

        let color_card = div()
            .w_full()
            .flex()
            .flex_col()
            .gap(px(7.))
            .p(px(7.))
            .rounded(px(11.))
            .bg(rgb(BG_CARD))
            .border_1()
            .border_color(rgb(0x2a313e))
            .child(custom_trigger)
            // 8 Curated Preset Swatches (4x2)
            .child(
                div()
                    .flex()
                    .flex_wrap()
                    .justify_center()
                    .gap(px(5.))
                    .w_full()
                    .children(PRESET_COLORS.map(|(k, c)| {
                        self.swatch_dot(
                            format!("preset-{c:06x}"),
                            c,
                            ui.swatch,
                            format!("{} {}", color_name(k), format_hex(c)),
                            cx,
                        )
                    })),
            )
            .when(!self.colors.is_empty(), |card| {
                card.child(
                    div()
                        .text_size(px(9.5))
                        .line_height(px(12.))
                        .font_weight(FontWeight::SEMIBOLD)
                        .text_color(rgb(SUBTLE))
                        .px(px(1.))
                        .child(tr!("view.recent_colors")),
                )
                .child(div().flex().flex_wrap().gap(px(3.)).w_full().children(
                    self.colors.iter().enumerate().map(|(idx, &c)| {
                        self.swatch_dot(
                            format!("recent-{idx}"),
                            c,
                            ui.recent_swatch,
                            format_hex(c),
                            cx,
                        )
                    }),
                ))
            });

        div()
            .id("rail")
            .flex()
            .flex_col()
            .flex_none()
            .w(px(ui.rail))
            .px(px(8.))
            .py(px(9.))
            .gap(px(7.))
            .bg(rgb(BG_RAIL))
            .border_r_1()
            .border_color(rgb(BORDER_ZONE))
            .child(rail_heading(tr!("view.tools_heading")))
            .child(grid.with_animation(
                (
                    "tool-grid",
                    self.session.prefs.button_size as usize * 2 + usize::from(chinese()),
                ),
                Animation::new(Duration::from_millis(140)),
                move |grid, t| {
                    if animate {
                        grid.opacity(0.75 + 0.25 * t)
                    } else {
                        grid
                    }
                },
            ))
            .child(div().w_full().h(px(1.)).bg(rgb(0x2d3543)))
            .child(rail_heading(tr!("view.color_heading")))
            .child(color_card)
    }

    fn drag_handle(&self, cx: &Context<Self>) -> Stateful<Div> {
        let handle = div()
            .id("drag-png")
            .cursor(CursorStyle::OpenHand)
            .flex()
            .items_center()
            .gap(px(5.))
            .h(px(26.))
            .pl(px(6.))
            .pr(px(10.))
            .rounded(px(7.))
            .bg(rgba(0x4da3ff1c))
            .border_1()
            .border_color(rgba(0x5ea9ff70))
            .text_size(px(11.5))
            .font_weight(FontWeight::SEMIBOLD)
            .text_color(rgb(0x7dbbff))
            .hover(|s| s.bg(rgba(0x4da3ff30)).border_color(rgb(BLUE)))
            .child(icon(Icon::Grip, 13., 0x7dbbff))
            .child(tr!("view.drag_png"));
        #[cfg(target_os = "macos")]
        return handle
            .on_drag(cx.weak_entity(), |_, _, _, cx| cx.new(|_| Empty))
            .external_drag_payload(|lab: &WeakEntity<Lab>, _, cx| {
                let path = lab.update(cx, |s, cx| s.prepare_drag(cx)).ok()??;
                Some(ExternalDragPayload::Files(FileDragPaths::new([(
                    path, false,
                )])))
            });
        #[cfg(windows)]
        return handle.on_mouse_down(
            MouseButton::Left,
            cx.listener(|s, e: &MouseDownEvent, _, _| s.session.drag_start = Some(e.position)),
        );
    }

    // ZONE 5: Bottom Status & Zoom Bar
    fn bottom_bar(&self, z: f32, pw: u32, ph: u32, cx: &Context<Self>) -> Div {
        let ui = self.layout;
        let d = &self.page.doc;
        let status = if self.failed {
            tr!("view.save_failed").to_string()
        } else if self.hint.is_some() {
            if self.session.prefs.hide_shortcuts {
                tr!("view.previous_saved").into()
            } else if cfg!(target_os = "macos") {
                tr!("view.previous_saved_mac").into()
            } else {
                tr!("view.previous_saved_ctrl").into()
            }
        } else {
            self.status.clone()
        };

        let zoom_icon_btn = |id: &'static str, kind: Icon, tip: &'static str, cmd: Cmd| {
            let key = self.cmd_shortcut(cmd).map(SharedString::from);
            div()
                .id(id)
                .flex()
                .items_center()
                .justify_center()
                .size(px(22.))
                .rounded(px(5.))
                .cursor_pointer()
                .hover(|v| v.bg(rgb(BG_TILE_HOVER)))
                .active(|v| v.opacity(0.7))
                .tooltip(make_tooltip(tip, key))
                .on_mouse_down(
                    MouseButton::Left,
                    cx.listener(move |s, _, w, cx| s.run(cmd, w, cx)),
                )
                .child(icon(kind, 13., ICON_FG))
        };

        let actual_key = self.cmd_shortcut(Actual).map(SharedString::from);
        let zoom_pill = div()
            .flex()
            .flex_none()
            .items_center()
            .gap(px(2.))
            .p(px(2.))
            .h(px(26.))
            .rounded(px(7.))
            .bg(rgb(BG_PILL))
            .border_1()
            .border_color(rgb(BORDER_PILL))
            .child(zoom_icon_btn(
                "z-out",
                Icon::ZoomOut,
                tr!("view.zoom_out"),
                Minus,
            ))
            .child(
                div()
                    .px(px(5.))
                    .text_size(px(11.5))
                    .font_weight(FontWeight::MEDIUM)
                    .text_color(rgb(0xc7d2e2))
                    .child(format!(tr!("view.percent"), 100. * z)),
            )
            .child(zoom_icon_btn(
                "z-in",
                Icon::ZoomIn,
                tr!("view.zoom_in"),
                Plus,
            ))
            .child(div().mx(px(2.)).w(px(1.)).h(px(14.)).bg(rgb(BORDER_PILL)))
            .child(zoom_icon_btn("z-fit", Icon::Fit, tr!("view.fit"), Fit))
            .child(
                div()
                    .id("z-actual")
                    .flex()
                    .items_center()
                    .justify_center()
                    .h(px(22.))
                    .px(px(5.))
                    .rounded(px(5.))
                    .text_size(px(11.))
                    .font_weight(FontWeight::SEMIBOLD)
                    .text_color(rgb(ICON_FG))
                    .cursor_pointer()
                    .hover(|v| v.bg(rgb(BG_TILE_HOVER)).text_color(white()))
                    .tooltip(make_tooltip(tr!("main.actual"), actual_key))
                    .on_mouse_down(
                        MouseButton::Left,
                        cx.listener(|s, _, w, cx| s.run(Actual, w, cx)),
                    )
                    .child(tr!("view.actual")),
            );

        div()
            .flex()
            .flex_none()
            .items_center()
            .h(px(ui.bottom))
            .px(px(10.))
            .gap(px(10.))
            .bg(rgb(BG_SUB))
            .border_t_1()
            .border_color(rgb(BORDER_ZONE))
            .child(zoom_pill)
            .when(
                !self.session.running() && self.edit.is_none() && self.size_input.is_none(),
                |row| row.child(self.drag_handle(cx)),
            )
            .child(spacer())
            .child(
                div()
                    .text_size(px(12.))
                    .text_color(rgb(if self.failed { 0xff8790 } else { 0x7dbbff }))
                    .truncate()
                    .min_w_0()
                    .child(status)
                    .with_animation(
                        ("feedback", self.serial),
                        Animation::new(Duration::from_millis(140)),
                        |d, t| d.opacity(0.6 + 0.4 * t),
                    ),
            )
            .child(spacer())
            .child(quiet(tr_format!(
                "view.canvas_info",
                d.objects.len(),
                pw,
                ph
            )))
    }

    fn overlay(&self, cx: &Context<Self>) -> Div {
        let mut list = div()
            .id("work-list")
            .flex_1()
            .overflow_y_scroll()
            .flex()
            .flex_col()
            .gap(px(6.));
        for (row, cards) in self.history.chunks(3).enumerate() {
            list = list.child(div().flex().flex_none().gap(px(10.)).children(
                cards.iter().enumerate().map(|(col, card)| {
                    let index = row * 3 + col;
                    let (name, info) = &card.label;
                    let current = card.path.file_name().and_then(|n| n.to_str())
                        == Some(self.page.session.to_string().as_str());
                    div()
                        .id(("work", index))
                        .w(px(248.))
                        .flex_none()
                        .p(px(8.))
                        .bg(rgb(0x252b35))
                        .border_1()
                        .border_color(rgb(if current { BLUE } else { BORDER_ZONE }))
                        .rounded_lg()
                        .cursor_pointer()
                        .hover(|v| v.bg(rgb(0x2f3b4d)).border_color(rgb(BLUE)))
                        .active(|v| v.opacity(0.8))
                        .on_mouse_down(
                            MouseButton::Left,
                            cx.listener(move |s, _, w, cx| s.run(Restore(index), w, cx)),
                        )
                        .child(
                            div()
                                .w_full()
                                .h(px(116.))
                                .bg(rgb(BG_STAGE))
                                .rounded_md()
                                .overflow_hidden()
                                .flex()
                                .items_center()
                                .justify_center()
                                .map(|tile| {
                                    if let Some(image) = &card.image {
                                        tile.child(
                                            img(image.clone())
                                                .size_full()
                                                .object_fit(ObjectFit::Contain),
                                        )
                                    } else {
                                        tile.child(quiet(if card.loaded {
                                            tr!("view.no_preview")
                                        } else {
                                            tr!("view.loading")
                                        }))
                                    }
                                }),
                        )
                        .child(
                            div()
                                .mt(px(6.))
                                .flex()
                                .items_center()
                                .gap(px(6.))
                                .when(current, |d| {
                                    d.child(
                                        div()
                                            .text_color(rgb(BLUE))
                                            .text_xs()
                                            .child(tr!("view.current")),
                                    )
                                })
                                .child(div().flex_1().truncate().child(name.to_owned())),
                        )
                        .child(quiet(info.to_owned()))
                }),
            ));
        }
        div()
            .absolute()
            .inset_0()
            .bg(rgba(0x00000090))
            .flex()
            .items_center()
            .justify_center()
            .child(
                div()
                    .flex()
                    .flex_col()
                    .rounded_lg()
                    .p(px(16.))
                    .w(px(808.))
                    .h(px(560.))
                    .bg(rgb(BG_TOP))
                    .border_1()
                    .border_color(rgb(BORDER_ZONE))
                    .shadow_lg()
                    .child(
                        div()
                            .flex()
                            .items_center()
                            .gap(px(8.))
                            .h(px(40.))
                            .mb(px(8.))
                            .child(
                                div()
                                    .font_weight(FontWeight::BOLD)
                                    .text_size(px(14.))
                                    .child(tr!("view.history")),
                            )
                            .child(quiet(tr_format!("view.record_count", self.history.len())))
                            .child(spacer())
                            .child(self.text_button(
                                "btn-hist-close",
                                tr!("view.close"),
                                Cancel,
                                false,
                                cx,
                            )),
                    )
                    .child(list)
                    .with_animation(
                        "open-history",
                        Animation::new(Duration::from_millis(120)),
                        |d, t| d.opacity(0.5 + 0.5 * t),
                    ),
            )
    }
}

impl Render for Lab {
    fn render(&mut self, w: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        if let Some(section) = self.session.settings {
            return self.settings_page(section, cx);
        }
        self.refresh(w);
        let d = &self.page.doc;
        let (pw, ph) = (d.output_width, d.output_height);
        let vp = w.viewport_size();
        let ui = Layout::new(
            vp.width.into(),
            vp.height.into(),
            self.session.prefs.button_size,
            !self.session.prefs.hide_shortcuts,
        );
        self.layout = ui;
        let aw = f32::from(vp.width) - ui.rail;
        let ah = f32::from(vp.height) - ui.top() - ui.bottom;
        let z = self.zoom.unwrap_or_else(|| {
            ((aw - 96.) / pw as f32)
                .min((ah - 96.) / ph as f32)
                .clamp(0.01, 1.)
        });
        self.scale = z;
        let (width, height) = (pw as f32 * z, ph as f32 * z);
        let tex = self.texture.clone().unwrap();
        let origin = self.origin.clone();
        #[cfg(target_os = "macos")]
        let cursor = self.session.bridge.as_ref().map(|bridge| bridge.2);
        let dragging_existing = matches!(self.drag, Some(Drag::Change { .. }));
        let arrow_ink = (self.tool == Arrow
            && !self.space
            && self.hover == HoverTarget::None
            && !dragging_existing
            && !self.picker.open
            && !self.picker.eyedropper
            && self.history.is_empty()
            && self.edit.is_none()
            && self.size_input.is_none()
            && !self.session.running()
            && !self.busy)
            .then(|| self.current_ink_rgb());

        let (off_x, off_y, tex_w, tex_h) = self.preview_frame;
        let tex_w = if tex_w > 0 { tex_w } else { pw };
        let tex_h = if tex_h > 0 { tex_h } else { ph };
        let expanded_preview = off_x.abs() > 0.5 || off_y.abs() > 0.5 || tex_w != pw || tex_h != ph;

        let mut paper = div()
            .relative()
            .flex_none()
            .w(px(width))
            .h(px(height))
            .bg(white())
            .border_1()
            .border_color(rgba(0xffffff24))
            .shadow_lg()
            // Keep paper origin anchored stably even while an out-of-canvas preview expands around it.
            .child(
                canvas(
                    move |b, _, _| origin.set((b.origin.x.into(), b.origin.y.into())),
                    |_, _, _, _| (),
                )
                .size_full(),
            )
            .child(
                div()
                    .absolute()
                    .left(px(-off_x * z))
                    .top(px(-off_y * z))
                    .w(px(tex_w as f32 * z))
                    .h(px(tex_h as f32 * z))
                    .when(expanded_preview, |d| {
                        d.border_1().border_color(rgba(0x5ea9ff88)).shadow_lg()
                    })
                    .child(
                        canvas(
                            |_, _, _| (),
                            move |b, _, w, _| {
                                let _ = w.paint_image(b, b, Default::default(), tex, 0, false);
                            },
                        )
                        .size_full(),
                    ),
            );

        if let Some(i) = self.selected
            && self.edit.is_none()
            && self.crop.is_none()
            && let Some(m) = self.preview.as_ref().unwrap_or(d).objects.get(i)
        {
            let r = m.extent();
            paper = paper.child(
                rect(R::new(d.output(r.a()), d.output(r.b())), z)
                    .border_1()
                    .border_color(rgb(0x4599ff)),
            );
            for handle in m.handles() {
                let at = d.output(handle);
                paper = paper.child(
                    div()
                        .absolute()
                        .left(px(at.x as f32 * z - 5.))
                        .top(px(at.y as f32 * z - 5.))
                        .size(px(10.))
                        .bg(white())
                        .border_2()
                        .border_color(rgb(0x1674dd))
                        .rounded_full(),
                )
            }
        }

        if let Some(r) = self.crop {
            let box_ = R::new(d.output(r.a()), d.output(r.b()));
            let end = p(pw.into(), ph.into());
            for area in [
                R::new(P::default(), p(end.x, box_.y)),
                R::new(p(0., box_.b().y), end),
                R::new(p(0., box_.y), p(box_.x, box_.b().y)),
                R::new(p(box_.b().x, box_.y), p(end.x, box_.b().y)),
            ] {
                paper = paper.child(rect(area, z).bg(rgba(0x07132788)))
            }
            paper = paper.child(rect(box_, z).border_2().border_color(rgb(BLUE)))
        }

        if let Some(edit) = &self.edit {
            let q = d.output(edit.at);
            let x = q.x as f32 * z;
            let y = q.y as f32 * z;
            let ew = aw.min(560.).min((width - x + 40.).max(248.));
            #[cfg(windows)]
            let eh = edit.input.read(cx).height();
            #[cfg(target_os = "macos")]
            let eh = edit
                .input
                .height(ew)
                .clamp(44., (ah - 16.).clamp(100., 320.));
            let (ox, oy) = self.origin.get();
            let left = (x - 5.).clamp(
                ui.rail + 4. - ox,
                (f32::from(vp.width) - ew - ox - 4.).max(ui.rail + 4. - ox),
            );
            let top = (y - 4.).clamp(
                ui.top() + 4. - oy,
                (f32::from(vp.height) - eh - oy - ui.bottom - 4.).max(ui.top() + 4. - oy),
            );
            #[cfg(target_os = "macos")]
            {
                let key = (
                    left.round() as i32,
                    top.round() as i32,
                    ew.round() as i32,
                    eh.round() as i32,
                    self.raster_version,
                );
                let (backdrop, bw, bh) = self.text_backdrop_rgba(left, top, ew, eh, z);
                edit.input.set_backdrop(key, &backdrop, bw, bh);
            }
            let frame = div()
                .absolute()
                .left(px(left))
                .top(px(top))
                .w(px(ew))
                .h(px(eh))
                .rounded(px(4.))
                .border_1()
                .border_color(rgba(0x5ea9ff99));
            #[cfg(windows)]
            let frame = frame.overflow_hidden().child(edit.input.clone());
            #[cfg(target_os = "macos")]
            let frame = frame.child(edit.input.view.clone());
            paper = paper.child(frame);
        }

        let picker_popover =
            (self.picker.open && !self.picker.eyedropper).then(|| self.color_popover(w, cx));

        #[cfg(target_os = "macos")]
        let restore_cursor: u32 = if matches!(self.drag, Some(Drag::Change { handle: None, .. })) {
            3 // closedHand
        } else if matches!(
            self.drag,
            Some(Drag::Change {
                handle: Some(_),
                ..
            })
        ) || self.hover == HoverTarget::Handle
        {
            2 // pointingHand
        } else if self.hover == HoverTarget::Object {
            1 // openHand
        } else {
            0 // arrow
        };
        let stage_cursor = if self.picker.eyedropper {
            CursorStyle::Crosshair
        } else if self.space {
            CursorStyle::OpenHand
        } else if matches!(self.drag, Some(Drag::Change { handle: None, .. })) {
            CursorStyle::ClosedHand
        } else if matches!(
            self.drag,
            Some(Drag::Change {
                handle: Some(_),
                ..
            })
        ) || self.hover == HoverTarget::Handle
        {
            CursorStyle::PointingHand
        } else if self.hover == HoverTarget::Object {
            CursorStyle::OpenHand
        } else if self.tool == Text {
            CursorStyle::IBeam
        } else if self.tool == Select || self.tool == Arrow {
            CursorStyle::Arrow
        } else {
            CursorStyle::Crosshair
        };

        div()
            .relative()
            .size_full()
            .flex()
            .flex_col()
            .track_focus(&self.focus)
            .text_size(px(ui.text))
            .text_color(rgb(TEXT))
            .bg(rgb(BG_STAGE))
            .on_drop(cx.listener(Self::dropped))
            .on_key_down(cx.listener(Self::key))
            .on_key_up(cx.listener(|s, e: &KeyUpEvent, _, cx| {
                if e.keystroke.key == "space" {
                    s.space = false;
                    cx.notify()
                }
            }))
            .on_mouse_move(cx.listener(|s, e: &MouseMoveEvent, _, cx| {
                if s.picker.eyedropper {
                    let sampled = s.sample_canvas_at(e.position);
                    if sampled != s.picker.hover_color {
                        s.picker.hover_color = sampled;
                        cx.notify();
                    }
                    return;
                }
                if e.pressed_button == Some(MouseButton::Left) {
                    if s.picker.drag.is_some() {
                        s.update_picker_drag(e.position, cx);
                        return;
                    }
                    if s.slider_drag.is_some() {
                        s.update_slider_drag(e.position, cx);
                        return;
                    }
                    #[cfg(windows)]
                    if let Some(start) = s.session.drag_start {
                        let delta = e.position - start;
                        if delta.x.abs().max(delta.y.abs()) >= px(4.) {
                            s.session.drag_start = None;
                            s.begin_file_drag(cx)
                        }
                        return;
                    }
                    s.motion(e.position, cx)
                } else {
                    s.update_hover(e.position, e.modifiers.alt, cx);
                }
            }))
            .on_mouse_up(MouseButton::Left, cx.listener(Self::up))
            .on_mouse_up_out(MouseButton::Left, cx.listener(Self::up))
            // Zone 1: Primary Command Bar
            .child(self.top_bar(cx).with_animation(
                ("capture-bar", self.session.running() as usize),
                Animation::new(Duration::from_millis(130)),
                |d, t| d.opacity(0.7 + t * 0.3),
            ))
            // Zone 2: Context & Transform Bar
            .child(self.context_bar(cx))
            // Zone 3 (Left Rail) + Zone 4 (Canvas Stage)
            .child(
                div().flex().flex_1().min_h_0().child(self.tools(cx)).child(
                    div()
                        .relative()
                        .flex_1()
                        .min_w_0()
                        .h_full()
                        .bg(rgb(BG_STAGE))
                        // Subtle 20px dot grid background + full-stage custom tool cursor area
                        .child(
                            canvas(
                                |_, _, _| (),
                                move |bounds, _, w, _| {
                                    #[cfg(target_os = "macos")]
                                    if let Some(set_cursor) = cursor {
                                        let scalar = |v: Pixels| f64::from(f32::from(v));
                                        // SAFETY: the signed bridge lives for the process lifetime and
                                        // queues only scalar values. A zero width disables the drawing cursor.
                                        unsafe {
                                            set_cursor(
                                                scalar(bounds.origin.x),
                                                scalar(bounds.origin.y),
                                                if arrow_ink.is_some() {
                                                    scalar(bounds.size.width)
                                                } else {
                                                    0.
                                                },
                                                scalar(bounds.size.height),
                                                arrow_ink.unwrap_or(restore_cursor),
                                            );
                                        }
                                    }
                                    #[cfg(windows)]
                                    crate::win_cursor::update(bounds, w.scale_factor(), arrow_ink);
                                    let step = 20.0f32;
                                    let bw = f32::from(bounds.size.width);
                                    let bh = f32::from(bounds.size.height);
                                    let dot_color = rgba(0xffffff0b);
                                    let mut y = 10.0;
                                    while y < bh {
                                        let mut x = 10.0;
                                        while x < bw {
                                            w.paint_quad(fill(
                                                Bounds::new(
                                                    bounds.origin + point(px(x), px(y)),
                                                    size(px(1.5), px(1.5)),
                                                ),
                                                dot_color,
                                            ));
                                            x += step;
                                        }
                                        y += step;
                                    }
                                },
                            )
                            .absolute()
                            .inset_0(),
                        )
                        .child(
                            div()
                                .id("view")
                                .relative()
                                .size_full()
                                .overflow_scroll()
                                .track_scroll(&self.scroll)
                                .cursor(stage_cursor)
                                .on_mouse_down(MouseButton::Left, cx.listener(Self::down))
                                .on_pinch(cx.listener(|s, e: &PinchEvent, _, cx| {
                                    s.zoom = Some((s.scale * (1. + e.delta)).clamp(0.01, 8.));
                                    cx.notify()
                                }))
                                .child(
                                    div()
                                        .flex()
                                        .justify_center()
                                        .items_center()
                                        .w(px(aw.max(width + 96.)))
                                        .h(px(ah.max(height + 96.)))
                                        .child(paper),
                                ),
                        )
                        .when_some(picker_popover, |stage, pop| stage.child(pop)),
                ),
            )
            // Zone 5: Bottom Status & Zoom Bar
            .child(self.bottom_bar(z, pw, ph, cx))
            .when(!self.history.is_empty(), |d| d.child(self.overlay(cx)))
    }
}

#[cfg(test)]
mod layout_tests {
    use super::Layout;
    #[test]
    fn unified_five_zone_layout_fits_smallest_editor() {
        for hints in [true, false] {
            for n in 0..=2 {
                let ui = Layout::new(960., 600., n, hints);
                let color_card_h =
                    16. + 28. + (2. * ui.swatch + 5.) + 14. + (2. * ui.recent_swatch + 4.) + 24.;
                let rail_height =
                    18. + 28. + 1. + 36. + 5. * ui.tile_h + ui.crop_h + 25. + color_card_h;
                assert!(
                    rail_height <= 600. - ui.top() - ui.bottom + 1.0,
                    "rail_height={rail_height} exceeded available={} for size={n}",
                    600. - ui.top() - ui.bottom
                );
                assert!(ui.rail - 16. >= 2. * ui.tile_w + 5.);
                assert!(ui.rail - 30. >= 4. * ui.swatch + 15.);
                assert!(ui.rail - 30. >= 5. * ui.recent_swatch + 12.);
                assert!(ui.btn_h >= 28.);
                assert!(ui.tile_h >= 30.);
            }
        }
    }
}
