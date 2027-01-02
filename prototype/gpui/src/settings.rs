// Settings has its own focus and layout. The document, undo history and zoom
// stay in Lab while the canvas is out of the render tree.
use super::*;
use session::NativeAction as N;

const TEXT: u32 = 0xf1f4f8;
const SECONDARY: u32 = 0xa9b4c3;
const BLUE: u32 = 0x79baff;
const SURFACE: u32 = 0x21262e;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Section {
    General,
    Shortcuts,
    Files,
    About,
}

impl Section {
    const ALL: [Self; 4] = [Self::General, Self::Shortcuts, Self::Files, Self::About];
    fn title(self) -> &'static str {
        match self {
            Self::General => tr!("settings.general"),
            Self::Shortcuts => tr!("settings.shortcuts"),
            Self::Files => tr!("settings.files"),
            Self::About => tr!("view.about"),
        }
    }
    fn icon(self) -> impl IntoElement {
        let color = match self {
            Self::General => 0x337dda,
            Self::Shortcuts => 0x775bcb,
            Self::Files => 0x178473,
            Self::About => 0x52647e,
        };
        div()
            .size(px(26.))
            .flex_none()
            .rounded(px(7.))
            .bg(rgb(color))
            .flex()
            .items_center()
            .justify_center()
            .child(
                canvas(
                    |_, _, _| (),
                    move |bounds, _, w, _| {
                        let mut path = PathBuilder::stroke(px(1.5));
                        let pos = |x: f32, y: f32| bounds.origin + point(px(x), px(y));
                        let mut line = |points: &[(f32, f32)]| {
                            path.move_to(pos(points[0].0, points[0].1));
                            for &(x, y) in &points[1..] {
                                path.line_to(pos(x, y))
                            }
                        };
                        match self {
                            Self::General => {
                                for (x, y) in [(6., 4.), (12., 9.), (8., 14.)] {
                                    line(&[(1., y), (x - 2., y)]);
                                    line(&[(x + 2., y), (17., y)]);
                                    line(&[
                                        (x - 1.6, y - 1.6),
                                        (x + 1.6, y - 1.6),
                                        (x + 1.6, y + 1.6),
                                        (x - 1.6, y + 1.6),
                                        (x - 1.6, y - 1.6),
                                    ]);
                                }
                            }
                            Self::Shortcuts => {
                                line(&[
                                    (1.5, 3.5),
                                    (16.5, 3.5),
                                    (16.5, 14.5),
                                    (1.5, 14.5),
                                    (1.5, 3.5),
                                ]);
                                for y in [6.5, 9.] {
                                    for x in [4., 7., 10., 13.] {
                                        line(&[(x, y), (x + 1.2, y)])
                                    }
                                }
                                line(&[(5.5, 12.), (12.5, 12.)]);
                            }
                            Self::Files => {
                                line(&[
                                    (1.5, 3.),
                                    (7., 3.),
                                    (9., 5.5),
                                    (16.5, 5.5),
                                    (16.5, 15.),
                                    (1.5, 15.),
                                    (1.5, 3.),
                                ]);
                                line(&[(2., 8.), (16., 8.)]);
                            }
                            Self::About => {
                                let circle: Vec<_> = (0..=24)
                                    .map(|i| {
                                        let (s, c) =
                                            (i as f32 * std::f32::consts::TAU / 24.).sin_cos();
                                        (9. + 7.2 * c, 9. + 7.2 * s)
                                    })
                                    .collect();
                                line(&circle);
                                line(&[(9., 5.), (9., 6.6)]);
                                line(&[(9., 8.2), (9., 13.)]);
                            }
                        }
                        if let Ok(p) = path.build() {
                            w.paint_path(p, white());
                        }
                    },
                )
                .size(px(18.)),
            )
    }
}

fn brand(size: f32) -> impl IntoElement {
    static LOGO: std::sync::OnceLock<Arc<Image>> = std::sync::OnceLock::new();
    let logo = LOGO.get_or_init(|| {
        Arc::new(Image::from_bytes(
            ImageFormat::Png,
            include_bytes!("../../../site/assets/app-icon.png").to_vec(),
        ))
    });
    img(logo.clone()).size(px(size)).flex_none()
}
fn stack() -> Div {
    div().flex().flex_col().min_w_0()
}
fn inline() -> Div {
    div().flex().items_center().gap(px(8.))
}
fn muted(value: impl Into<SharedString>) -> Div {
    div()
        .text_color(rgb(SECONDARY))
        .text_size(px(13.))
        .line_height(px(19.))
        .child(value.into())
}
fn group() -> Div {
    stack()
        .w_full()
        .flex_none()
        .bg(rgb(SURFACE))
        .border_1()
        .border_color(rgb(0x343c47))
        .rounded(px(12.))
        .overflow_hidden()
}
fn rule() -> Div {
    div().mx(px(20.)).h(px(1.)).flex_none().bg(rgb(0x373d47))
}
fn row(title: &'static str, detail: impl Into<SharedString>, control: impl IntoElement) -> Div {
    let detail = detail.into();
    inline()
        .px(px(20.))
        .py(px(15.))
        .min_h(px(64.))
        .gap(px(22.))
        .child(
            stack()
                .flex_1()
                .gap(px(4.))
                .child(div().font_weight(FontWeight::MEDIUM).child(title))
                .when(!detail.is_empty(), |d| d.child(muted(detail))),
        )
        .child(control)
}
fn heading(title: &'static str) -> Div {
    div()
        .text_color(rgb(SECONDARY))
        .font_weight(FontWeight::SEMIBOLD)
        .text_size(px(13.))
        .mb(px(9.))
        .child(title)
}

impl Lab {
    fn setting(&self, action: N, cx: &Context<Self>) -> Stateful<Div> {
        div()
            .id(SharedString::from(format!("setting-{action:?}")))
            .flex()
            .flex_none()
            .items_center()
            .justify_center()
            .whitespace_nowrap()
            .tab_index(0)
            .border_1()
            .border_color(transparent_black())
            .rounded(px(7.))
            .focus_visible(|d| d.border_color(rgb(BLUE)))
            .when(!self.busy, |d| {
                d.cursor_pointer()
                    .active(|d| d.opacity(0.7))
                    .on_click(cx.listener(move |s, _, w, cx| s.capture_action(action, w, cx)))
            })
            .when(self.busy, |d| d.opacity(0.55))
    }
    fn setting_button(
        &self,
        label: impl Into<SharedString>,
        action: N,
        cx: &Context<Self>,
    ) -> Stateful<Div> {
        self.setting(action, cx)
            .h(px(32.))
            .px(px(13.))
            .text_size(px(13.))
            .bg(rgb(0x353e4b))
            .hover(|d| d.bg(rgb(0x445061)))
            .child(label.into())
    }
    fn toggle_control(&self, action: N, checked: bool, cx: &Context<Self>) -> Stateful<Div> {
        self.setting(action, cx)
            .w(px(42.))
            .h(px(24.))
            .rounded_full()
            .px(px(3.))
            .bg(rgb(if checked { 0x3785de } else { 0x4a535e }))
            .hover(|d| d.border_color(rgb(0xb8d1ef)))
            .when(checked, |d| d.justify_end())
            .when(!checked, |d| d.justify_start())
            .child(div().size(px(16.)).rounded_full().bg(white()))
    }
    fn options_group(&self, choices: &[(&'static str, N, bool)], cx: &Context<Self>) -> Div {
        inline()
            .flex_none()
            .gap(px(2.))
            .bg(rgb(0x15191f))
            .p(px(3.))
            .rounded(px(9.))
            .children(choices.iter().map(|&(label, action, selected)| {
                self.setting(action, cx)
                    .h(px(30.))
                    .px(px(13.))
                    .text_size(px(13.))
                    .when(selected, |d| {
                        d.bg(rgb(0x2c5077))
                            .text_color(rgb(0xe8f4ff))
                            .border_color(rgb(0x4b78a7))
                    })
                    .when(!selected, |d| {
                        d.text_color(rgb(SECONDARY)).hover(|d| d.bg(rgb(0x292f39)))
                    })
                    .child(label)
            }))
    }
    fn general(&self, cx: &Context<Self>) -> Div {
        let prefs = &self.session.prefs;
        let size = prefs.button_size.min(2);
        let languages = self.options_group(
            &[
                ("English", N::Language(false), !chinese()),
                ("繁體中文", N::Language(true), chinese()),
            ],
            cx,
        );
        let sizes = self.options_group(
            &[
                (tr!("settings.small"), N::Buttons(0), size == 0),
                (tr!("settings.medium"), N::Buttons(1), size == 1),
                (tr!("settings.large"), N::Buttons(2), size == 2),
            ],
            cx,
        );
        let appearance = group()
            .child(row(
                tr!("settings.language"),
                tr!("settings.language_hint"),
                languages,
            ))
            .child(rule())
            .child(row(tr!("settings.size"), tr!("settings.size_hint"), sizes));
        let behavior = group();
        #[cfg(target_os = "macos")]
        let behavior = behavior
            .child(row(
                tr!("settings.menu_bar"),
                tr!("settings.menu_bar_hint"),
                self.toggle_control(N::MenuBar, prefs.show_menu_bar, cx),
            ))
            .child(rule());
        let behavior = behavior
            .child(row(
                tr!("settings.hints"),
                tr!("settings.hints_hint"),
                self.toggle_control(N::ShortcutHints, !prefs.hide_shortcuts, cx),
            ))
            .child(rule())
            .child(row(
                tr!("view.reduce_motion"),
                tr!("settings.motion_hint"),
                self.toggle_control(N::ReduceMotion, cx.reduce_motion(), cx),
            ));
        stack()
            .child(heading(tr!("settings.interface")))
            .child(appearance)
            .child(div().mt(px(24.)).child(heading(tr!("settings.behavior"))))
            .child(behavior)
    }
    fn key_settings(&self, cx: &Context<Self>) -> Div {
        let prefs = &self.session.prefs;
        let key = |i| {
            let active = self.session.binding == Some(i);
            let label = if active {
                tr!("settings.listening").to_string()
            } else {
                prefs
                    .global_label(i)
                    .unwrap_or_else(|| tr!("view.unassigned").into())
            };
            self.setting_button(label, N::Bind(i), cx)
                .min_w(px(116.))
                .when(active, |d| d.bg(rgb(0x285b97)).border_color(rgb(BLUE)))
        };
        let page = stack()
            .child(heading(tr!("settings.global")))
            .child(
                group()
                    .child(row(
                        tr!("view.capture_copy"),
                        tr!("settings.copy_hint"),
                        key(0),
                    ))
                    .child(rule())
                    .child(row(tr!("view.stop"), tr!("settings.stop_hint"), key(1))),
            )
            .child(div().mt(px(10.)).child(muted(if cfg!(windows) {
                tr!("session.global_help")
            } else {
                tr!("session.bind_help")
            })))
            .child(div().mt(px(24.)).child(heading(tr!("settings.tools"))));
        #[cfg(target_os = "macos")]
        return page.child(group().child(row(
            tr!("settings.tool_keys"),
            tr!("settings.tool_hint"),
            self.setting_button(tr!("settings.customize"), N::ToolOptions, cx),
        )));
        #[cfg(windows)]
        {
            let mut visible = prefs.clone();
            visible.hide_shortcuts = false;
            let tools = [
                (Select, tr!("view.select")),
                (Arrow, tr!("view.arrow")),
                (Text, tr!("view.text")),
                (Rectangle, tr!("view.rectangle")),
                (RoundedRectangle, tr!("view.rounded_rectangle")),
                (Ellipse, tr!("view.ellipse")),
                (Line, tr!("view.line")),
                (Pen, tr!("view.pen")),
                (Highlight, tr!("view.highlight")),
                (Pixelate, tr!("view.pixelate")),
                (Crop, tr!("view.crop")),
            ];
            let mut list = group();
            for pair in tools.chunks(2) {
                list = list.child(inline().px(px(16.)).py(px(7.)).gap(px(32.)).children(
                    pair.iter().map(|&(tool, name)| {
                        let active = self.session.binding_tool == Some(tool);
                        let label = if active {
                            tr!("settings.listening").to_string()
                        } else {
                            visible
                                .hint(Cmd::Pick(tool))
                                .unwrap_or_else(|| tr!("view.unassigned").into())
                        };
                        inline()
                            .w(relative(0.46))
                            .justify_between()
                            .child(name)
                            .child(
                                self.setting_button(label, N::BindTool(tool), cx)
                                    .min_w(px(62.))
                                    .when(active, |d| d.bg(rgb(0x285b97))),
                            )
                    }),
                ));
            }
            page.child(list)
        }
    }
    fn files(&self, cx: &Context<Self>) -> Div {
        let prefs = &self.session.prefs;
        let folder = |title: &'static str, path: &Option<PathBuf>, change, reset| {
            let full = path
                .clone()
                .or_else(dirs::download_dir)
                .map(|p| p.display().to_string())
                .unwrap_or_else(|| tr!("view.downloads").into());
            inline()
                .px(px(20.))
                .py(px(17.))
                .gap(px(14.))
                .child(
                    stack()
                        .flex_1()
                        .gap(px(5.))
                        .child(div().font_weight(FontWeight::MEDIUM).child(title))
                        .child(muted(full).truncate()),
                )
                .when(path.is_some(), |d| {
                    d.child(self.setting_button(tr!("view.reset"), reset, cx))
                })
                .child(self.setting_button(tr!("settings.change"), change, cx))
        };
        let page = stack()
            .child(heading(tr!("settings.locations")))
            .child(
                group()
                    .child(folder(
                        tr!("view.folder"),
                        &prefs.folder,
                        N::Folder,
                        N::ResetFolder,
                    ))
                    .child(rule())
                    .child(folder(
                        tr!("view.export_folder"),
                        &prefs.export_folder,
                        N::ExportFolder,
                        N::ResetExport,
                    )),
            )
            .child(div().mt(px(10.)).child(muted(tr!("settings.save_hint"))));
        #[cfg(target_os = "macos")]
        let page = page.child(div().mt(px(24.)).child(heading("macOS"))).child(
            group()
                .child(row(
                    tr!("settings.shadows"),
                    tr!("settings.shadow_hint"),
                    self.toggle_control(N::Shadow, !prefs.no_shadow, cx),
                ))
                .child(rule())
                .child(row(
                    tr!("settings.system"),
                    tr!("settings.system_hint"),
                    self.setting_button(tr!("settings.manage"), N::MacOptions, cx),
                )),
        );
        page
    }
    fn about(&self, cx: &Context<Self>) -> Div {
        let platform = if cfg!(windows) {
            "Windows · x64"
        } else {
            "macOS · Apple Silicon"
        };
        stack()
            .child(
                inline().gap(px(16.)).mb(px(24.)).child(brand(80.)).child(
                    stack()
                        .gap(px(4.))
                        .child(
                            div()
                                .text_size(px(24.))
                                .font_weight(FontWeight::SEMIBOLD)
                                .child(APP_NAME),
                        )
                        .child(muted(format!(
                            "{} {}",
                            tr!("view.version"),
                            self.session.version
                        ))),
                ),
            )
            .child(
                group()
                    .child(row(tr!("view.platform"), "", muted(platform)))
                    .child(rule())
                    .child(row(
                        tr!("view.updates"),
                        "GitHub Releases",
                        self.setting_button(tr!("settings.check"), N::CheckUpdate, cx),
                    )),
            )
            .child(div().mt(px(22.)).child(muted(tr!("view.local_processing"))))
            .child(
                inline()
                    .mt(px(18.))
                    .child(self.setting_button(tr!("view.site"), N::Website, cx))
                    .child(self.setting_button("GitHub", N::Repository, cx)),
            )
    }
    pub(super) fn settings_page(&self, section: Section, cx: &Context<Self>) -> Div {
        let sidebar = stack()
            .w(px(214.))
            .flex_none()
            .h_full()
            .bg(rgb(0x1b1f26))
            .border_r_1()
            .border_color(rgb(0x303640))
            .px(px(14.))
            .py(px(24.))
            .gap(px(5.))
            .child(
                inline()
                    .pl(px(7.))
                    .mb(px(22.))
                    .gap(px(10.))
                    .child(brand(34.))
                    .child(
                        div()
                            .text_size(px(19.))
                            .font_weight(FontWeight::SEMIBOLD)
                            .child(tr!("view.settings")),
                    ),
            )
            .children(Section::ALL.map(|tab| {
                self.setting(N::Section(tab), cx)
                    .h(px(44.))
                    .justify_start()
                    .gap(px(10.))
                    .px(px(9.))
                    .rounded(px(9.))
                    .when(tab == section, |d| {
                        d.bg(rgb(0x2a405a)).text_color(rgb(0xdceeff))
                    })
                    .when(tab != section, |d| {
                        d.text_color(rgb(0xc6ced9)).hover(|d| d.bg(rgb(0x282f39)))
                    })
                    .child(tab.icon())
                    .child(tab.title())
            }))
            .child(div().flex_1())
            .child(
                div()
                    .pl(px(10.))
                    .child(muted(format!("{APP_NAME}  {}", self.session.version))),
            );
        let body = match section {
            Section::General => self.general(cx),
            Section::Shortcuts => self.key_settings(cx),
            Section::Files => self.files(cx),
            Section::About => self.about(cx),
        };
        let animated = !cx.reduce_motion();
        let content = stack()
            .w_full()
            .max_w(px(830.))
            .h_full()
            .px(px(40.))
            .py(px(28.))
            .child(
                inline()
                    .mb(px(28.))
                    .justify_between()
                    .child(
                        div()
                            .text_size(px(25.))
                            .font_weight(FontWeight::SEMIBOLD)
                            .child(section.title()),
                    )
                    .child(
                        self.setting_button(tr!("view.done"), N::Editor, cx)
                            .px(px(19.))
                            .bg(rgb(BLUE))
                            .text_color(rgb(0x0b223d))
                            .font_weight(FontWeight::SEMIBOLD)
                            .hover(|d| d.bg(rgb(0x9dceff))),
                    ),
            )
            .child(
                div()
                    .id(("settings-body", section as usize))
                    .flex_1()
                    .min_h_0()
                    .overflow_y_scroll()
                    .child(body.with_animation(
                        ("settings-in", section as usize),
                        Animation::new(Duration::from_millis(130)),
                        move |d, t| {
                            if animated {
                                d.opacity(0.7 + 0.3 * t)
                            } else {
                                d
                            }
                        },
                    )),
            )
            .child(div().mt(px(14.)).child(muted(
                if self.serial == self.session.settings_serial {
                    tr!("settings.saved").to_string()
                } else {
                    self.status.clone()
                },
            )));
        div()
            .size_full()
            .flex()
            .bg(rgb(0x14181e))
            .text_size(px(14.))
            .text_color(rgb(TEXT))
            .track_focus(&self.focus)
            .on_key_down(cx.listener(Self::key))
            .child(sidebar)
            .child(
                div()
                    .flex_1()
                    .min_w_0()
                    .flex()
                    .justify_center()
                    .child(content),
            )
    }
}
