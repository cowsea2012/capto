use super::*;
use Cmd::*;
use session::{NativeAction as N, State};
#[derive(Clone, Copy, Default)]
pub(super) struct Layout {
    button: f32,
    text: f32,
    pad: f32,
    rail: f32,
    tile: f32,
    swatch: f32,
    header: f32,
    row: f32,
    stack: bool,
    tight: bool,
}
impl Layout {
    fn new(width: f32, height: f32, size: u8, hints: bool) -> Self {
        let step = size.min(2) as f32;
        let button = 24. + step * 4.;
        let rail = 164. + step * 16.;
        let stack = hints && width < (if cfg!(windows) { 1270. } else { 1150. }) + step * 45.;
        let tight = width < 1140.;
        let text = (12. + step).min(if tight { 13. } else { 14. });
        let row = button + 8.;
        let header = if stack { 42. + step * 2. } else { row + 2. };
        let swatch = 22. + step * 2.;
        // Reserve room for the size switch, divider and all 16 color swatches.
        let available = height - header - 3. * row - button - 3. * swatch - 90.;
        let preferred = if hints { 37. + 3. * step } else { button + 4. };
        let tile = preferred.min((available / 6.).floor().max(32.));
        Self {
            button,
            rail,
            stack,
            tight,
            text,
            row,
            header,
            swatch,
            tile,
            pad: if tight { 4. + step } else { 6. + step * 2. },
        }
    }
    fn top(self) -> f32 {
        self.header + 2. * self.row
    }
    fn bar(self, h: f32) -> Div {
        bar(h)
            .gap(px(if self.tight { 4. } else { 6. }))
            .px(px(if self.tight { 7. } else { 12. }))
    }
}

const PANEL: u32 = 0x202328;
const MUTED: u32 = 0x9eabbc;
const BLUE: u32 = 0x73b3ff;
const TEXT: u32 = 0xebf0f7;
// Separate silhouettes at small sizes: a mouse pointer and a long shaft with a broad head.
fn tool_icon(tool: Tool, active: bool) -> impl IntoElement {
    let vertices: &[(f32, f32)] = match tool {
        Select => &[
            (2., 1.),
            (15., 10.),
            (9., 10.5),
            (12., 16.),
            (9., 17.),
            (6., 11.5),
            (2., 15.),
        ],
        Arrow => &[
            (1., 14.),
            (10., 5.),
            (6., 2.),
            (17., 1.),
            (16., 12.),
            (13., 8.),
            (4., 17.),
        ],
        _ => unreachable!(),
    };
    canvas(
        |_, _, _| (),
        move |bounds, _, w, _| {
            let mut path = PathBuilder::fill();
            for (i, &(x, y)) in vertices.iter().enumerate() {
                let pos = bounds.origin + point(px(x), px(y));
                if i == 0 {
                    path.move_to(pos)
                } else {
                    path.line_to(pos)
                }
            }
            path.close();
            if let Ok(shape) = path.build() {
                w.paint_path(shape, rgb(if active { BLUE } else { TEXT }));
            }
        },
    )
    .size(px(18.))
    .flex_none()
}
fn bar(h: f32) -> Div {
    div()
        .flex()
        .flex_none()
        .items_center()
        .gap(px(6.))
        .px(px(12.))
        .h(px(h))
        .bg(rgb(PANEL))
}
fn spacer() -> Div {
    div().flex_1()
}
fn divider() -> Div {
    div().mx(px(4.)).w(px(1.)).h(px(20.)).bg(rgb(0x39404a))
}
fn quiet(s: impl Into<SharedString>) -> Div {
    div()
        .text_size(px(12.))
        .text_color(rgb(MUTED))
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
    fn button(&self, label: &'static str, cmd: Cmd, cx: &Context<Self>) -> Stateful<Div> {
        let [r, g, b, _] = self.brush.color.bytes();
        let ink = u32::from_be_bytes([0, r, g, b]);
        let prefs = &self.session.prefs;
        let shortcut = if self.edit.is_some() && cmd == Commit && !prefs.hide_shortcuts {
            Some(
                if cfg!(windows) {
                    "Ctrl+Enter"
                } else {
                    tr!("key.finish_text")
                }
                .into(),
            )
        } else {
            let cmd = if cmd == Export(self.export_jpeg) {
                ExportCurrent
            } else {
                cmd
            };
            prefs.hint(cmd)
        };
        let active = match cmd {
            Native(N::Buttons(n)) => prefs.button_size.min(2) == n,
            Native(N::ShortcutHints) => !prefs.hide_shortcuts,
            Native(N::Shadow) => !self.session.prefs.no_shadow,
            Native(N::Audio) => self.session.audio,
            #[cfg(windows)]
            Native(N::BindTool) => self.session.binding_tool.is_some(),
            Native(N::Bind(i)) => self.session.binding == Some(i),
            Native(N::Settings) => self.session.settings,
            Pick(t) => self.tool == t,
            Color(c) => c == ink,
            History => self.hint.is_some(),
            Export(jpeg) => jpeg == self.export_jpeg,
            Motion => cx.reduce_motion(),
            Fill => self.brush.filled,
            Lock => self.lock,
            _ => false,
        };
        let disabled = match cmd {
            Native(N::Language | N::Buttons(_) | N::About) => self.session.running(),
            Native(N::Stop) => !self.session.state.can_stop(),
            Native(_) => !self.session.ready || self.session.running(),
            _ if self.session.running() => true,
            Undo => !self.page.can_undo() && !self.replacements.available(true),
            Redo => !self.page.can_redo() && !self.replacements.available(false),
            Quality(n) if n < 0 => self.page.doc.jpeg_quality <= 0.01,
            Quality(_) => self.page.doc.jpeg_quality >= 1.,
            Delete | Layer(_) | Duplicate => self.selected.is_none(),
            _ => false,
        };
        let bg = match cmd {
            Native(N::Stop) => 0xc2354c,
            Native(N::Shot("region", false)) => 0x285b97,
            Color(c) => c,
            History if active => 0x245c9e,
            Copy | Commit => BLUE,
            _ if active => 0x2e4766,
            Pick(_) => PANEL,
            _ => 0x2e3239,
        };
        div()
            .id(SharedString::from(format!("{cmd:?}")))
            .flex()
            .items_center()
            .justify_center()
            .flex_none()
            .h(px(self.layout.button))
            .text_size(px(self.layout.text))
            .line_height(px(self.layout.text + 3.))
            .whitespace_nowrap()
            .min_w(px(self.layout.button))
            .px(px(self.layout.pad))
            .rounded(px(6.))
            .bg(rgb(bg))
            .border_1()
            .border_color(rgb(if active { BLUE } else { bg }))
            .text_color(rgb(if matches!(cmd, Copy | Commit) {
                0x142337
            } else {
                TEXT
            }))
            .when(matches!(cmd, Pick(_) | Native(N::Language)), |d| {
                d.w(px((self.layout.rail - 20.) / 2.))
                    .px(px(2.))
                    .h(px(self.layout.tile))
            })
            .when(matches!(cmd, Native(N::Buttons(_))), |d| d.px_0().flex_1())
            .when(matches!(cmd, Color(_)), |d| {
                d.min_w_0()
                    .size(px(self.layout.swatch))
                    .rounded_full()
                    .px_0()
                    .border_2()
                    .border_color(rgb(if active { 0xffffff } else { PANEL }))
            })
            .when(disabled, |d| d.opacity(0.4))
            .when(!disabled, |d| {
                d.cursor_pointer()
                    .hover(|v| v.border_color(rgb(BLUE)))
                    .active(|v| v.opacity(0.68))
                    .on_mouse_down(
                        MouseButton::Left,
                        cx.listener(move |s, _, w, cx| s.run(cmd, w, cx)),
                    )
            })
            .map(|d| match cmd {
                Pick(tool @ (Select | Arrow)) => d.child(
                    div()
                        .flex()
                        .items_center()
                        .gap(px(5.))
                        .child(tool_icon(tool, active))
                        .child(label),
                ),
                Color(_) => d,
                _ => d.child(label),
            })
            .when_some(shortcut, |d, key| {
                let tool = matches!(cmd, Pick(_));
                let light = matches!(cmd, Copy | Commit);

                d.px(px(if tool { 1. } else { self.layout.pad.min(6.) }))
                    .gap(px(4.))
                    .when(tool, |d| d.flex_col().justify_center().gap(px(0.)))
                    .child(
                        div()
                            .flex_none()
                            .whitespace_nowrap()
                            .text_size(px(if key.len() > 10 { 9. } else { 10. }))
                            .line_height(px(13.))
                            .when(tool, |d| d.min_w(px(18.)).text_center())
                            .rounded(px(4.))
                            .px(px(3.))
                            .bg(rgba(if light { 0xffffff40 } else { 0xffffff10 }))
                            .text_color(rgb(if light {
                                0x163c63
                            } else if active || cmd == Native(N::Stop) {
                                0xffffff
                            } else {
                                0xc0cbd9
                            }))
                            .child(key),
                    )
            })
    }
    fn tools(&self, cx: &Context<Self>) -> impl IntoElement {
        let ui = self.layout;
        let tools = [
            (tr!("view.select"), Select),
            (tr!("view.arrow"), Arrow),
            (tr!("view.text"), Text),
            (tr!("view.rectangle"), Rectangle),
            (tr!("view.rounded_rectangle"), RoundedRectangle),
            (tr!("view.ellipse"), Ellipse),
            (tr!("view.line"), Line),
            (tr!("view.pen"), Pen),
            (tr!("view.highlight"), Highlight),
            (tr!("view.pixelate"), Pixelate),
            (tr!("view.crop"), Crop),
        ];
        let grid = div()
            .flex()
            .flex_wrap()
            .flex_none()
            .gap(px(4.))
            .w_full()
            .children(tools.map(|(label, t)| self.button(label, Pick(t), cx)))
            .child(
                self.button(tr!("view.language"), Native(N::Language), cx)
                    .text_color(rgb(BLUE)),
            );
        let palette = || div().flex().flex_wrap().flex_none().w_full().gap(px(3.));
        let sizes = div()
            .flex()
            .items_center()
            .gap(px(4.))
            .w_full()
            .flex_none()
            .child(quiet(tr!("view.buttons")))
            .children(
                [tr!("view.small"), tr!("view.medium"), tr!("view.large")]
                    .into_iter()
                    .enumerate()
                    .map(|(n, label)| self.button(label, Native(N::Buttons(n as u8)), cx)),
            );
        let animate = !cx.reduce_motion();
        div()
            .id("rail")
            .flex()
            .flex_col()
            .flex_none()
            .w(px(ui.rail))
            .p(px(8.))
            .gap(px(6.))
            .bg(rgb(PANEL))
            .child(sizes)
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
            .child(div().w_full().h(px(1.)).bg(rgb(0x393e46)))
            .child(
                palette().children(
                    [
                        (tr!("view.pink"), 0xff296e),
                        (tr!("view.blue"), 0x1674dd),
                        (tr!("view.green"), 0x098561),
                        (tr!("view.orange"), 0xff932c),
                        (tr!("view.white"), 0xffffff),
                        (tr!("view.black"), 0x090b0f),
                    ]
                    .map(|(label, c)| self.button(label, Color(c), cx)),
                ),
            )
            .when(!self.colors.is_empty(), |rail| {
                rail.child(quiet(tr!("view.recent_colors")).line_height(px(15.)))
                    .child(
                        palette().children(
                            [
                                "recent0", "recent1", "recent2", "recent3", "recent4", "recent5",
                                "recent6", "recent7", "recent8", "recent9",
                            ]
                            .into_iter()
                            .zip(&self.colors)
                            .map(|(id, &c)| self.button(id, Color(c), cx).id(id)),
                        ),
                    )
            })
    }
    fn drag_handle(&self, cx: &Context<Self>) -> Stateful<Div> {
        let handle = div()
            .id("drag-png")
            .cursor(CursorStyle::OpenHand)
            .px(px(10.))
            .py(px(6.))
            .rounded_md()
            .text_color(rgb(BLUE))
            .hover(|s| s.bg(rgb(0x303844)))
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
    fn capture_bar(&self, cx: &Context<Self>) -> Div {
        let button = |title, act| self.button(title, Native(act), cx);
        let row = self.layout.bar(self.layout.row).bg(rgb(0x1c2026));
        if !self.session.ready {
            return row.child(quiet(tr!("view.offline")));
        }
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
                .child(spacer())
                .child(div().text_color(rgb(0xff8996)).child(label))
                .when(self.session.state.can_stop(), |d| {
                    d.child(button(tr!("view.stop"), N::Stop))
                })
                .child(spacer());
        }
        if self.session.settings {
            let prefs = &self.session.prefs;
            let key = |i| {
                prefs
                    .global_label(i)
                    .unwrap_or_else(|| tr!("view.unassigned").to_string())
            };
            #[cfg(windows)]
            let row = row.child(button(tr!("view.bind_tool"), N::BindTool));
            return row
                .child(button(
                    if cfg!(windows) {
                        tr!("view.global_capture")
                    } else {
                        tr!("view.capture_key")
                    },
                    N::Bind(0),
                ))
                .child(quiet(key(0)))
                .child(button(tr!("view.stop_key"), N::Bind(1)))
                .child(quiet(key(1)))
                .when(cfg!(target_os = "macos"), |r| {
                    r.child(button(tr!("view.shadows"), N::Shadow))
                })
                .child(spacer())
                .child(button(
                    if prefs.hide_shortcuts {
                        tr!("view.hints_off")
                    } else {
                        tr!("view.hints_on")
                    },
                    N::ShortcutHints,
                ))
                .child(button(tr!("view.about"), N::About))
                .child(button(tr!("view.done_settings"), N::Settings));
        }
        row.when(!self.layout.tight, |r| {
            r.child(quiet(tr!("view.capture_edit")))
        })
        .child(button(tr!("view.region"), N::Shot("region", false)))
        .child(button(tr!("view.display"), N::Shot("display", false)))
        .child(button(tr!("view.window"), N::Shot("window", false)))
        .child(divider())
        .child(button(tr!("view.capture_copy"), N::Shot("region", true)))
        .child(spacer())
        .when(self.session.denied, |r| {
            r.child(button(tr!("view.permissions"), N::Privacy))
        })
        .when(self.session.saved.is_some(), |r| {
            r.child(button(tr!("view.reveal"), N::Reveal))
        })
        .child(button(tr!("view.record"), N::Record))
        .child(button(
            if self.session.audio {
                tr!("view.audio_on")
            } else {
                tr!("view.audio_off")
            },
            N::Audio,
        ))
        .child(divider())
        .child(button(tr!("view.settings"), N::Settings))
    }
    fn options(&self, cx: &Context<Self>) -> Div {
        let b = |s, c| self.button(s, c, cx);
        let d = &self.page.doc;
        let row = self.layout.bar(self.layout.row).bg(rgb(0x191d22));
        if self.session.settings {
            let folder = |label, choose, reset, path: &Option<PathBuf>| {
                let current = path
                    .as_ref()
                    .map(|p| p.to_string_lossy().into_owned())
                    .unwrap_or_else(|| tr!("view.downloads").into());
                div()
                    .flex()
                    .flex_1()
                    .min_w_0()
                    .items_center()
                    .gap(px(6.))
                    .child(b(label, Native(choose)))
                    .child(quiet(current).truncate().flex_1().min_w_0())
                    .when(path.is_some(), |r| {
                        r.child(b(tr!("view.reset"), Native(reset)))
                    })
            };
            return row
                .child(folder(
                    tr!("view.folder"),
                    N::Folder,
                    N::ResetFolder,
                    &self.session.prefs.folder,
                ))
                .child(divider())
                .child(folder(
                    tr!("view.export_folder"),
                    N::ExportFolder,
                    N::ResetExport,
                    &self.session.prefs.export_folder,
                ));
        }
        if let Some(input) = &self.size_input {
            return row
                .child(quiet(if self.crop.is_some() {
                    tr!("view.crop_range")
                } else {
                    tr!("view.output_size")
                }))
                .child(div().w(px(216.)).child(input.clone()))
                .when(self.crop.is_none(), |r| {
                    r.child(b(tr!("view.lock_ratio"), Lock))
                        .child(quiet(if self.lock {
                            tr!("view.lock_help")
                        } else {
                            tr!("view.size_help")
                        }))
                })
                .child(spacer())
                .child(b(tr!("main.cancel"), Cancel))
                .child(b(tr!("view.apply"), Commit));
        }
        if let Some(r) = self.crop {
            let mut preview = d.clone();
            preview.trim(r);
            return row
                .child(quiet(tr_format!(
                    "view.crop_size",
                    preview.output_width,
                    preview.output_height
                )))
                .child(b(tr!("view.enter_size"), Size))
                .child(spacer())
                .child(b(tr!("main.cancel"), Cancel))
                .child(b(tr!("view.apply_crop"), Commit));
        }
        if self.edit.is_some() {
            return row
                .child(quiet(tr!("view.text_edit")))
                .child(spacer())
                .child(b(tr!("main.cancel"), Cancel))
                .child(b(tr!("view.done"), Commit));
        }
        let tool = self
            .selected
            .map(|i| d.objects[i].tool)
            .unwrap_or(self.tool);
        let size = match tool {
            Text | Stamp => tr_format!("view.font_size", self.brush.font_size),
            Pixelate => tr_format!("view.strength", self.brush.width * 2.),
            Highlight => tr_format!("view.pen_width", self.brush.width * 4.),
            _ => tr_format!("view.line_width", self.brush.width),
        };
        row.when(!matches!(tool, Select | Crop), |r| {
            r.child(quiet(size))
                .child(b(tr!("view.minus"), Weight(-1)))
                .child(b(tr!("view.plus"), Weight(1)))
        })
        .when(
            matches!(tool, Rectangle | RoundedRectangle | Ellipse),
            |r| r.child(b(tr!("view.fill"), Fill)),
        )
        .when(self.selected.is_some(), |r| {
            r.child(divider())
                .child(b(tr!("view.duplicate"), Duplicate))
                .child(b(tr!("view.bring_front"), Layer(true)))
                .child(b(tr!("view.send_back"), Layer(false)))
                .child(b(tr!("view.delete"), Delete))
        })
        .child(spacer())
        .child(b(tr!("view.rotate_left"), Rotate(3)))
        .child(b(tr!("view.rotate_right"), Rotate(1)))
        .child(b(tr!("view.rotate_half"), Rotate(2)))
        .child(b(tr!("view.resize"), Size))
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
                        .bg(rgb(0x2b3038))
                        .border_1()
                        .border_color(rgb(if current { BLUE } else { 0x39404a }))
                        .rounded_lg()
                        .cursor_pointer()
                        .hover(|v| v.bg(rgb(0x36465b)).border_color(rgb(BLUE)))
                        .active(|v| v.opacity(0.8))
                        .on_mouse_down(
                            MouseButton::Left,
                            cx.listener(move |s, _, w, cx| s.run(Restore(index), w, cx)),
                        )
                        .child(
                            div()
                                .w_full()
                                .h(px(116.))
                                .bg(rgb(0x181b20))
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
            .bg(rgba(0x00000088))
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
                    .bg(rgb(PANEL))
                    .child(
                        bar(44.)
                            .child(tr!("view.history"))
                            .child(quiet(tr_format!("view.record_count", self.history.len())))
                            .child(spacer())
                            .child(self.button(tr!("view.close"), Cancel, cx)),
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
        let ah = f32::from(vp.height) - ui.top() - ui.row;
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
        let arrow_ink = (self.tool == Arrow
            && !self.space
            && self.history.is_empty()
            && self.edit.is_none()
            && self.size_input.is_none()
            && !self.session.running()
            && !self.busy)
            .then(|| {
                let [r, g, b, _] = self.brush.color.bytes();
                u32::from_be_bytes([0, r, g, b])
            });
        let mut paper = div()
            .relative()
            .flex_none()
            .w(px(width))
            .h(px(height))
            .bg(white())
            .shadow_lg()
            .child(
                canvas(
                    move |b, _, _| origin.set((b.origin.x.into(), b.origin.y.into())),
                    move |b, _, w, _| {
                        #[cfg(target_os = "macos")]
                        if let Some(set_cursor) = cursor {
                            // The scroll viewport includes the margins around the paper.
                            // Keep the image bounds for drawing and hit testing only.
                            let rect = w.content_mask().bounds;
                            let scalar = |v: Pixels| f64::from(f32::from(v));
                            // SAFETY: the signed bridge lives for the process lifetime and
                            // queues only scalar values. A zero width disables the drawing cursor.
                            unsafe {
                                set_cursor(
                                    scalar(rect.origin.x),
                                    scalar(rect.origin.y),
                                    if arrow_ink.is_some() {
                                        scalar(rect.size.width)
                                    } else {
                                        0.
                                    },
                                    scalar(rect.size.height),
                                    arrow_ink.unwrap_or_default(),
                                );
                            }
                        }
                        #[cfg(windows)]
                        crate::win_cursor::update(
                            w.content_mask().bounds,
                            w.scale_factor(),
                            arrow_ink,
                        );
                        let _ = w.paint_image(b, b, Default::default(), tex, 0, false);
                    },
                )
                .size_full(),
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
                (f32::from(vp.height) - eh - oy - ui.row - 4.).max(ui.top() + 4. - oy),
            );
            let frame = div()
                .absolute()
                .left(px(left))
                .top(px(top))
                .w(px(ew))
                .h(px(eh))
                .border_1()
                .border_color(rgb(BLUE));
            #[cfg(windows)]
            let frame = frame.overflow_hidden().child(edit.input.clone());
            #[cfg(target_os = "macos")]
            let frame = frame.child(edit.input.view.clone());
            paper = paper.child(frame);
        }
        let b = |s, c| self.button(s, c, cx);
        let top = |s, c| b(s, c).when(ui.stack, |d| d.flex_col().h(px(ui.header - 5.)).gap(px(0.)));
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
        div()
            .relative()
            .size_full()
            .flex()
            .flex_col()
            .track_focus(&self.focus)
            .text_size(px(ui.text))
            .text_color(rgb(TEXT))
            .bg(rgb(0x14171b))
            .on_drop(cx.listener(Self::dropped))
            .on_key_down(cx.listener(Self::key))
            .on_key_up(cx.listener(|s, e: &KeyUpEvent, _, cx| {
                if e.keystroke.key == "space" {
                    s.space = false;
                    cx.notify()
                }
            }))
            .on_mouse_move(cx.listener(|s, e: &MouseMoveEvent, _, cx| {
                if e.pressed_button == Some(MouseButton::Left) {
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
                }
            }))
            .on_mouse_up(MouseButton::Left, cx.listener(Self::up))
            .on_mouse_up_out(MouseButton::Left, cx.listener(Self::up))
            .child(
                ui.bar(ui.header)
                    .child(top(tr!("view.new"), New))
                    .child(top(tr!("view.open"), Open))
                    .child(top(tr!("view.paste_image"), PasteImage))
                    .child(div().relative().flex_none().child(
                        b(tr!("view.history"), History).with_animation(
                            ("restore-hint", self.hint.unwrap_or(0)),
                            Animation::new(Duration::from_millis(820)),
                            {
                                let pulse = self.hint.is_some() && !cx.reduce_motion();
                                move |button, t| {
                                    if pulse {
                                        button.opacity(
                                            1. - 0.42 * (t * std::f32::consts::TAU).sin().powi(2),
                                        )
                                    } else {
                                        button
                                    }
                                }
                            },
                        ),
                    ))
                    .child(top(tr!("view.save_project"), Save))
                    .child(spacer())
                    .child(top(tr!("view.undo"), Undo))
                    .child(top(tr!("view.redo"), Redo))
                    .child(spacer())
                    .child(top(tr!("view.png"), Export(false)))
                    .child(top(tr!("view.jpeg"), Export(true)))
                    .child(
                        div()
                            .flex()
                            .items_center()
                            .gap(px(4.))
                            .pl(px(8.))
                            .rounded(px(7.))
                            .bg(rgb(0x16191e))
                            .when(!ui.tight, |r| r.child(quiet(tr!("view.quality"))))
                            .child(
                                b(tr!("view.minus"), Quality(-5))
                                    .id("quality-down")
                                    .px(px(5.)),
                            )
                            .child(
                                div()
                                    .w(px(40.))
                                    .text_center()
                                    .child(format!(tr!("view.percent"), d.jpeg_quality * 100.)),
                            )
                            .child(b(tr!("view.plus"), Quality(5)).id("quality-up").px(px(5.))),
                    )
                    .child(divider())
                    .child(top(tr!("view.copy_image"), Copy)),
            )
            .child(self.capture_bar(cx).with_animation(
                (
                    "capture-bar",
                    self.session.settings as usize + 2 * self.session.running() as usize,
                ),
                Animation::new(Duration::from_millis(130)),
                |d, t| d.opacity(0.65 + t * 0.35),
            ))
            .child(self.options(cx))
            .child(
                div().flex().flex_1().min_h_0().child(self.tools(cx)).child(
                    div()
                        .id("view")
                        .flex_1()
                        .min_w_0()
                        .h_full()
                        .overflow_scroll()
                        .track_scroll(&self.scroll)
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
                                .cursor(if self.space {
                                    CursorStyle::OpenHand
                                } else if self.tool == Text {
                                    CursorStyle::IBeam
                                } else if self.tool == Select || self.tool == Arrow {
                                    CursorStyle::Arrow
                                } else {
                                    CursorStyle::Crosshair
                                })
                                .on_mouse_down(MouseButton::Left, cx.listener(Self::down))
                                .child(paper),
                        ),
                ),
            )
            .child(
                ui.bar(ui.row)
                    .child(b(tr!("view.zoom_out"), Minus))
                    .child(quiet(format!(tr!("view.percent"), 100. * z)))
                    .child(b(tr!("view.zoom_in"), Plus))
                    .child(b(tr!("view.fit"), Fit))
                    .child(b(tr!("view.actual"), Actual))
                    .child(divider())
                    .child(b(tr!("view.reduce_motion"), Motion))
                    .when(
                        !self.session.running() && self.edit.is_none() && self.size_input.is_none(),
                        |row| row.child(self.drag_handle(cx)),
                    )
                    .child(spacer())
                    .child(
                        div()
                            .text_color(rgb(if self.failed { 0xff8790 } else { BLUE }))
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
                    ))),
            )
            .when(!self.history.is_empty(), |d| d.child(self.overlay(cx)))
    }
}

#[cfg(test)]
mod layout_tests {
    use super::Layout;
    #[test]
    fn two_columns_and_full_color_history_fit_the_smallest_editor() {
        for hints in [true, false] {
            for n in 0..=2 {
                let ui = Layout::new(960., 600., n, hints);
                // Rail padding, five gaps, six tile rows, picker, divider, label and three color rows.
                let rail_height = 16.
                    + 5. * 6.
                    + 6. * ui.tile
                    + 5. * 4.
                    + ui.button
                    + 1.
                    + 15.
                    + 3. * ui.swatch
                    + 3.;
                assert!(rail_height <= 600. - ui.top() - ui.row);
                assert!(ui.rail - 16. >= 6. * ui.swatch + 5. * 3.);
                assert!(ui.button >= 24.);
            }
        }
    }
}
