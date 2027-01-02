use crate::model::Tool;
use gpui::{prelude::*, *};

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Icon {
    // 11 Tools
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
    // File & History
    NewFile,
    OpenFolder,
    PasteImage,
    History,
    Save,
    Undo,
    Redo,
    // Capture & Audio & Settings
    Region,
    Display,
    Window,
    RegionCopy,
    AudioOn,
    AudioOff,
    Settings,
    // Copy & Transform & Object Actions
    Copy,
    RotateLeft,
    RotateRight,
    Rotate180,
    Resize,
    FillHollow,
    FillSolid,
    Duplicate,
    BringFront,
    SendBack,
    Delete,
    // Bottom & Picker
    ZoomOut,
    ZoomIn,
    Fit,
    Grip,
    Eyedropper,
    Close,
}

impl From<Tool> for Icon {
    fn from(tool: Tool) -> Self {
        match tool {
            Tool::Select => Self::Select,
            Tool::Arrow => Self::Arrow,
            Tool::Text => Self::Text,
            Tool::Rectangle => Self::Rectangle,
            Tool::RoundedRectangle => Self::RoundedRectangle,
            Tool::Ellipse => Self::Ellipse,
            Tool::Line => Self::Line,
            Tool::Pen => Self::Pen,
            Tool::Highlight => Self::Highlight,
            Tool::Pixelate => Self::Pixelate,
            Tool::Crop => Self::Crop,
            Tool::Stamp => Self::Text,
        }
    }
}

pub struct TooltipView {
    pub label: SharedString,
    pub key: Option<SharedString>,
}

impl Render for TooltipView {
    fn render(&mut self, _w: &mut Window, _cx: &mut Context<Self>) -> impl IntoElement {
        div()
            .flex()
            .items_center()
            .gap(px(7.))
            .px(px(9.))
            .py(px(5.))
            .rounded(px(7.))
            .bg(rgb(0x10141b))
            .border_1()
            .border_color(rgb(0x3c4759))
            .shadow_lg()
            .text_size(px(11.5))
            .text_color(rgb(0xf1f5fa))
            .whitespace_nowrap()
            .child(self.label.clone())
            .when_some(self.key.clone(), |d, key| {
                d.child(
                    div()
                        .text_size(px(10.))
                        .line_height(px(13.))
                        .px(px(5.))
                        .py(px(1.))
                        .rounded(px(4.))
                        .bg(rgb(0x232b38))
                        .border_1()
                        .border_color(rgb(0x364152))
                        .text_color(rgb(0x9eb2ca))
                        .child(key),
                )
            })
    }
}

pub fn make_tooltip(
    label: impl Into<SharedString>,
    key: Option<SharedString>,
) -> impl Fn(&mut Window, &mut App) -> AnyView + 'static {
    let label = label.into();
    move |_w, cx| {
        let label = label.clone();
        let key = key.clone();
        cx.new(|_| TooltipView { label, key }).into()
    }
}

pub fn icon(kind: Icon, size: f32, color: u32) -> impl IntoElement {
    canvas(
        |_, _, _| (),
        move |bounds, _, w, _| {
            paint_icon(kind, bounds, size, rgb(color), w);
        },
    )
    .size(px(size))
    .flex_none()
}

fn paint_icon(kind: Icon, bounds: Bounds<Pixels>, size: f32, color: Rgba, w: &mut Window) {
    let s = size / 24.0;
    let pt = |x: f32, y: f32| bounds.origin + point(px(x * s), px(y * s));
    let stroke_w = (size * 0.085).clamp(1.35, 2.25);

    let paint_stroke = |w: &mut Window, width: f32, col: Rgba, build: &dyn Fn(&mut PathBuilder)| {
        let mut p = PathBuilder::stroke(px(width));
        build(&mut p);
        if let Ok(path) = p.build() {
            w.paint_path(path, col);
        }
    };
    let paint_fill = |w: &mut Window, col: Rgba, build: &dyn Fn(&mut PathBuilder)| {
        let mut p = PathBuilder::fill();
        build(&mut p);
        if let Ok(path) = p.build() {
            w.paint_path(path, col);
        }
    };
    let line = |p: &mut PathBuilder, pts: &[(f32, f32)]| {
        if let Some(&(x0, y0)) = pts.first() {
            p.move_to(pt(x0, y0));
            for &(x, y) in &pts[1..] {
                p.line_to(pt(x, y));
            }
        }
    };
    let poly = |p: &mut PathBuilder, pts: &[(f32, f32)]| {
        line(p, pts);
        p.close();
    };
    let rect_path = |p: &mut PathBuilder, x: f32, y: f32, rw: f32, rh: f32| {
        poly(p, &[(x, y), (x + rw, y), (x + rw, y + rh), (x, y + rh)]);
    };
    let rrect_path = |p: &mut PathBuilder, x: f32, y: f32, rw: f32, rh: f32, r: f32| {
        let r = r.min(rw * 0.5).min(rh * 0.5);
        let corner = |p: &mut PathBuilder, cx: f32, cy: f32, a0: f32, a1: f32, first: bool| {
            let steps = 6usize;
            for i in 0..=steps {
                let t = i as f32 / steps as f32;
                let a = (a0 + (a1 - a0) * t).to_radians();
                let pos = pt(cx + r * a.cos(), cy + r * a.sin());
                if first && i == 0 {
                    p.move_to(pos);
                } else {
                    p.line_to(pos);
                }
            }
        };
        corner(p, x + rw - r, y + r, -90.0, 0.0, true);
        corner(p, x + rw - r, y + rh - r, 0.0, 90.0, false);
        corner(p, x + r, y + rh - r, 90.0, 180.0, false);
        corner(p, x + r, y + r, 180.0, 270.0, false);
        p.close();
    };
    let ellipse_path = |p: &mut PathBuilder, cx: f32, cy: f32, rx: f32, ry: f32, steps: usize| {
        for i in 0..=steps {
            let a = i as f32 * std::f32::consts::TAU / steps as f32;
            let pos = pt(cx + rx * a.cos(), cy + ry * a.sin());
            if i == 0 {
                p.move_to(pos);
            } else {
                p.line_to(pos);
            }
        }
        p.close();
    };
    let arc_path =
        |p: &mut PathBuilder, cx: f32, cy: f32, r: f32, a0_deg: f32, a1_deg: f32, steps: usize| {
            for i in 0..=steps {
                let t = i as f32 / steps as f32;
                let a = (a0_deg + (a1_deg - a0_deg) * t).to_radians();
                let pos = pt(cx + r * a.cos(), cy + r * a.sin());
                if i == 0 {
                    p.move_to(pos);
                } else {
                    p.line_to(pos);
                }
            }
        };
    let muted = Rgba {
        a: color.a * 0.4,
        ..color
    };

    match kind {
        Icon::Select => {
            paint_fill(w, color, &|p| {
                poly(
                    p,
                    &[
                        (5.0, 2.8),
                        (19.0, 12.6),
                        (12.8, 13.4),
                        (16.0, 19.6),
                        (13.4, 20.9),
                        (10.2, 14.7),
                        (5.0, 19.2),
                    ],
                );
            });
        }
        Icon::Arrow => {
            paint_fill(w, color, &|p| {
                poly(
                    p,
                    &[
                        (3.8, 18.2),
                        (13.4, 8.6),
                        (9.8, 6.0),
                        (20.6, 3.4),
                        (17.9, 14.0),
                        (15.3, 10.5),
                        (5.7, 20.1),
                    ],
                );
            });
        }
        Icon::Text => {
            paint_stroke(w, stroke_w * 1.15, color, &|p| {
                line(p, &[(5.0, 7.2), (5.0, 4.5), (19.0, 4.5), (19.0, 7.2)]);
                line(p, &[(12.0, 4.5), (12.0, 19.8)]);
                line(p, &[(8.8, 19.8), (15.2, 19.8)]);
            });
        }
        Icon::Rectangle => {
            paint_stroke(w, stroke_w * 1.05, color, &|p| {
                rect_path(p, 3.8, 5.2, 16.4, 13.6);
            });
        }
        Icon::RoundedRectangle => {
            paint_stroke(w, stroke_w * 1.08, color, &|p| {
                rrect_path(p, 3.2, 5.2, 17.6, 13.6, 6.2);
            });
        }
        Icon::Ellipse => {
            paint_stroke(w, stroke_w * 1.05, color, &|p| {
                ellipse_path(p, 12.0, 12.0, 8.4, 6.8, 32);
            });
        }
        Icon::Line => {
            paint_stroke(w, stroke_w * 1.05, color, &|p| {
                line(p, &[(5.5, 18.5), (18.5, 5.5)]);
            });
            paint_fill(w, color, &|p| {
                ellipse_path(p, 5.2, 18.8, 2.0, 2.0, 14);
                ellipse_path(p, 18.8, 5.2, 2.0, 2.0, 14);
            });
        }
        Icon::Pen => {
            paint_stroke(w, stroke_w, color, &|p| {
                poly(
                    p,
                    &[
                        (16.2, 3.6),
                        (20.4, 7.8),
                        (8.2, 20.0),
                        (3.4, 20.6),
                        (4.0, 15.8),
                    ],
                );
                line(p, &[(13.5, 6.3), (17.7, 10.5)]);
            });
        }
        Icon::Highlight => {
            paint_stroke(w, stroke_w, color, &|p| {
                line(
                    p,
                    &[
                        (9.0, 11.2),
                        (3.5, 16.7),
                        (3.5, 19.6),
                        (11.5, 19.6),
                        (14.4, 16.7),
                    ],
                );
                poly(p, &[(14.5, 4.0), (21.0, 10.5), (14.4, 17.1), (7.9, 10.6)]);
            });
            paint_stroke(w, stroke_w * 1.35, muted, &|p| {
                line(p, &[(3.0, 22.0), (21.0, 22.0)]);
            });
        }
        Icon::Pixelate => {
            let cells = [
                (3.2, 3.2, true),
                (9.4, 3.2, false),
                (15.6, 3.2, true),
                (3.2, 9.4, false),
                (9.4, 9.4, true),
                (15.6, 9.4, false),
                (3.2, 15.6, true),
                (9.4, 15.6, false),
                (15.6, 15.6, true),
            ];
            paint_fill(w, color, &|p| {
                for &(x, y, strong) in &cells {
                    if strong {
                        rrect_path(p, x, y, 5.1, 5.1, 1.0);
                    }
                }
            });
            paint_fill(w, muted, &|p| {
                for &(x, y, strong) in &cells {
                    if !strong {
                        rrect_path(p, x, y, 5.1, 5.1, 1.0);
                    }
                }
            });
        }
        Icon::Crop => {
            paint_stroke(w, stroke_w * 1.05, color, &|p| {
                line(p, &[(6.5, 2.5), (6.5, 17.5), (21.5, 17.5)]);
                line(p, &[(2.5, 6.5), (17.5, 6.5), (17.5, 21.5)]);
            });
        }
        Icon::NewFile => {
            paint_stroke(w, stroke_w, color, &|p| {
                poly(
                    p,
                    &[
                        (5.0, 2.8),
                        (14.2, 2.8),
                        (19.2, 7.8),
                        (19.2, 21.2),
                        (5.0, 21.2),
                    ],
                );
                line(p, &[(14.0, 2.8), (14.0, 8.0), (19.2, 8.0)]);
                line(p, &[(12.0, 11.8), (12.0, 17.8)]);
                line(p, &[(9.0, 14.8), (15.0, 14.8)]);
            });
        }
        Icon::OpenFolder => {
            paint_stroke(w, stroke_w, color, &|p| {
                poly(
                    p,
                    &[
                        (2.8, 5.5),
                        (9.2, 5.5),
                        (11.4, 8.2),
                        (21.2, 8.2),
                        (21.2, 19.5),
                        (2.8, 19.5),
                    ],
                );
            });
        }
        Icon::PasteImage => {
            paint_stroke(w, stroke_w, color, &|p| {
                rrect_path(p, 8.2, 2.4, 7.6, 3.6, 1.0);
                line(
                    p,
                    &[
                        (8.0, 4.4),
                        (4.8, 4.4),
                        (4.8, 20.8),
                        (19.2, 20.8),
                        (19.2, 4.4),
                        (16.0, 4.4),
                    ],
                );
                line(p, &[(8.8, 14.0), (11.2, 16.4), (15.8, 11.2)]);
            });
        }
        Icon::History => {
            paint_stroke(w, stroke_w, color, &|p| {
                arc_path(p, 12.2, 12.2, 8.2, -145.0, 180.0, 28);
                line(p, &[(3.5, 4.0), (3.5, 8.8), (8.3, 8.8)]);
                line(p, &[(12.2, 7.4), (12.2, 12.2), (15.8, 14.4)]);
            });
        }
        Icon::Save => {
            paint_stroke(w, stroke_w, color, &|p| {
                poly(
                    p,
                    &[
                        (4.0, 3.5),
                        (16.5, 3.5),
                        (20.2, 7.2),
                        (20.2, 20.5),
                        (4.0, 20.5),
                    ],
                );
                rect_path(p, 7.5, 13.0, 9.0, 7.5);
                line(p, &[(7.5, 3.5), (7.5, 8.5), (15.0, 8.5), (15.0, 3.5)]);
            });
        }
        Icon::Undo => {
            paint_stroke(w, stroke_w * 1.05, color, &|p| {
                line(p, &[(9.2, 13.8), (4.2, 8.8), (9.2, 3.8)]);
                line(p, &[(4.5, 8.8), (15.5, 8.8)]);
                arc_path(p, 15.5, 14.0, 5.2, -90.0, 60.0, 16);
            });
        }
        Icon::Redo => {
            paint_stroke(w, stroke_w * 1.05, color, &|p| {
                line(p, &[(14.8, 13.8), (19.8, 8.8), (14.8, 3.8)]);
                line(p, &[(19.5, 8.8), (8.5, 8.8)]);
                arc_path(p, 8.5, 14.0, 5.2, 270.0, 120.0, 16);
            });
        }
        Icon::Region => {
            paint_stroke(w, stroke_w * 1.05, color, &|p| {
                line(p, &[(7.2, 3.5), (3.5, 3.5), (3.5, 7.2)]);
                line(p, &[(16.8, 3.5), (20.5, 3.5), (20.5, 7.2)]);
                line(p, &[(7.2, 20.5), (3.5, 20.5), (3.5, 16.8)]);
                line(p, &[(16.8, 20.5), (20.5, 20.5), (20.5, 16.8)]);
                line(p, &[(12.0, 7.5), (12.0, 16.5)]);
                line(p, &[(7.5, 12.0), (16.5, 12.0)]);
            });
        }
        Icon::Display => {
            paint_stroke(w, stroke_w, color, &|p| {
                rrect_path(p, 2.8, 3.8, 18.4, 13.0, 2.0);
                line(p, &[(12.0, 16.8), (12.0, 20.5)]);
                line(p, &[(8.0, 20.5), (16.0, 20.5)]);
            });
        }
        Icon::Window => {
            paint_stroke(w, stroke_w, color, &|p| {
                rrect_path(p, 3.2, 4.2, 17.6, 15.6, 2.0);
                line(p, &[(3.2, 9.2), (20.8, 9.2)]);
            });
            paint_fill(w, color, &|p| {
                ellipse_path(p, 6.5, 6.7, 0.9, 0.9, 10);
                ellipse_path(p, 9.5, 6.7, 0.9, 0.9, 10);
            });
        }
        Icon::RegionCopy => {
            paint_stroke(w, stroke_w, color, &|p| {
                line(p, &[(6.0, 3.2), (3.2, 3.2), (3.2, 6.0)]);
                line(p, &[(12.4, 3.2), (15.2, 3.2), (15.2, 6.0)]);
                line(p, &[(6.0, 15.2), (3.2, 15.2), (3.2, 12.4)]);
                line(p, &[(3.2, 8.6), (3.2, 9.8)]);
                line(p, &[(8.6, 3.2), (9.8, 3.2)]);
                rrect_path(p, 10.2, 10.2, 10.6, 10.6, 2.0);
                line(p, &[(13.6, 15.5), (17.4, 15.5)]);
                line(p, &[(15.5, 13.6), (15.5, 17.4)]);
            });
        }
        Icon::AudioOn => {
            paint_stroke(w, stroke_w, color, &|p| {
                poly(
                    p,
                    &[
                        (2.8, 9.2),
                        (6.6, 9.2),
                        (11.2, 5.2),
                        (11.2, 18.8),
                        (6.6, 14.8),
                        (2.8, 14.8),
                    ],
                );
                arc_path(p, 12.2, 12.0, 4.6, -45.0, 45.0, 12);
                arc_path(p, 12.2, 12.0, 8.0, -50.0, 50.0, 14);
            });
        }
        Icon::AudioOff => {
            paint_stroke(w, stroke_w, color, &|p| {
                poly(
                    p,
                    &[
                        (2.8, 9.2),
                        (6.6, 9.2),
                        (11.2, 5.2),
                        (11.2, 18.8),
                        (6.6, 14.8),
                        (2.8, 14.8),
                    ],
                );
                line(p, &[(15.4, 9.0), (21.2, 14.8)]);
                line(p, &[(21.2, 9.0), (15.4, 14.8)]);
            });
        }
        Icon::Settings => {
            paint_stroke(w, stroke_w, color, &|p| {
                ellipse_path(p, 12.0, 12.0, 3.2, 3.2, 18);
                ellipse_path(p, 12.0, 12.0, 6.8, 6.8, 24);
                for i in 0..8 {
                    let a = (i as f32 * 45.0).to_radians();
                    let (sa, ca) = a.sin_cos();
                    line(
                        p,
                        &[
                            (12.0 + 7.2 * ca, 12.0 + 7.2 * sa),
                            (12.0 + 9.6 * ca, 12.0 + 9.6 * sa),
                        ],
                    );
                }
            });
        }
        Icon::Copy => {
            paint_stroke(w, stroke_w * 1.05, color, &|p| {
                rrect_path(p, 8.8, 8.8, 12.2, 12.2, 2.2);
                line(
                    p,
                    &[
                        (5.8, 15.2),
                        (3.4, 15.2),
                        (3.4, 3.4),
                        (15.2, 3.4),
                        (15.2, 5.8),
                    ],
                );
            });
        }
        Icon::RotateLeft => {
            paint_stroke(w, stroke_w * 1.05, color, &|p| {
                arc_path(p, 12.2, 12.5, 7.6, -145.0, 180.0, 24);
                line(p, &[(4.2, 4.2), (4.2, 9.2), (9.2, 9.2)]);
            });
        }
        Icon::RotateRight => {
            paint_stroke(w, stroke_w * 1.05, color, &|p| {
                arc_path(p, 11.8, 12.5, 7.6, -35.0, -360.0, 24);
                line(p, &[(19.8, 4.2), (19.8, 9.2), (14.8, 9.2)]);
            });
        }
        Icon::Rotate180 => {
            paint_stroke(w, stroke_w, color, &|p| {
                arc_path(p, 12.0, 12.0, 7.6, 200.0, 340.0, 16);
                line(p, &[(18.6, 4.2), (19.4, 8.6), (15.2, 8.4)]);
                arc_path(p, 12.0, 12.0, 7.6, 20.0, 160.0, 16);
                line(p, &[(5.4, 19.8), (4.6, 15.4), (8.8, 15.6)]);
            });
        }
        Icon::Resize => {
            paint_stroke(w, stroke_w * 1.05, color, &|p| {
                line(p, &[(14.2, 3.8), (20.2, 3.8), (20.2, 9.8)]);
                line(p, &[(20.0, 4.0), (13.8, 10.2)]);
                line(p, &[(9.8, 20.2), (3.8, 20.2), (3.8, 14.2)]);
                line(p, &[(4.0, 20.0), (10.2, 13.8)]);
            });
        }
        Icon::FillHollow => {
            paint_stroke(w, stroke_w * 1.05, color, &|p| {
                rrect_path(p, 4.2, 4.2, 15.6, 15.6, 3.2);
            });
        }
        Icon::FillSolid => {
            paint_fill(w, muted, &|p| {
                rrect_path(p, 4.6, 4.6, 14.8, 14.8, 3.0);
            });
            paint_stroke(w, stroke_w * 1.05, color, &|p| {
                rrect_path(p, 4.2, 4.2, 15.6, 15.6, 3.2);
            });
        }
        Icon::Duplicate => {
            paint_stroke(w, stroke_w, color, &|p| {
                rrect_path(p, 8.4, 8.4, 12.0, 12.0, 2.0);
                line(
                    p,
                    &[
                        (5.8, 15.4),
                        (3.6, 15.4),
                        (3.6, 3.6),
                        (15.4, 3.6),
                        (15.4, 5.8),
                    ],
                );
                line(p, &[(14.4, 11.8), (14.4, 17.0)]);
                line(p, &[(11.8, 14.4), (17.0, 14.4)]);
            });
        }
        Icon::BringFront => {
            paint_fill(w, muted, &|p| {
                rrect_path(p, 8.0, 8.0, 8.0, 8.0, 1.5);
            });
            paint_stroke(w, stroke_w, color, &|p| {
                rrect_path(p, 8.0, 8.0, 8.0, 8.0, 1.5);
                line(
                    p,
                    &[
                        (4.8, 10.2),
                        (3.0, 10.2),
                        (3.0, 3.0),
                        (10.2, 3.0),
                        (10.2, 4.8),
                    ],
                );
                line(
                    p,
                    &[
                        (13.8, 19.2),
                        (13.8, 21.0),
                        (21.0, 21.0),
                        (21.0, 13.8),
                        (19.2, 13.8),
                    ],
                );
            });
        }
        Icon::SendBack => {
            paint_stroke(w, stroke_w, color, &|p| {
                rrect_path(p, 3.0, 3.0, 7.6, 7.6, 1.5);
                rrect_path(p, 13.4, 13.4, 7.6, 7.6, 1.5);
                line(p, &[(13.4, 7.2), (16.8, 7.2), (16.8, 10.6)]);
                line(p, &[(7.2, 13.4), (7.2, 16.8), (10.6, 16.8)]);
            });
        }
        Icon::Delete => {
            paint_stroke(w, stroke_w, color, &|p| {
                line(p, &[(3.8, 6.2), (20.2, 6.2)]);
                line(p, &[(9.0, 6.2), (9.0, 3.8), (15.0, 3.8), (15.0, 6.2)]);
                line(p, &[(5.6, 6.2), (6.8, 20.2), (17.2, 20.2), (18.4, 6.2)]);
                line(p, &[(10.2, 10.4), (10.2, 16.4)]);
                line(p, &[(13.8, 10.4), (13.8, 16.4)]);
            });
        }
        Icon::ZoomOut => {
            paint_stroke(w, stroke_w * 1.2, color, &|p| {
                line(p, &[(5.5, 12.0), (18.5, 12.0)]);
            });
        }
        Icon::ZoomIn => {
            paint_stroke(w, stroke_w * 1.2, color, &|p| {
                line(p, &[(5.5, 12.0), (18.5, 12.0)]);
                line(p, &[(12.0, 5.5), (12.0, 18.5)]);
            });
        }
        Icon::Fit => {
            paint_stroke(w, stroke_w * 1.05, color, &|p| {
                line(p, &[(4.2, 9.2), (4.2, 4.2), (9.2, 4.2)]);
                line(p, &[(19.8, 9.2), (19.8, 4.2), (14.8, 4.2)]);
                line(p, &[(4.2, 14.8), (4.2, 19.8), (9.2, 19.8)]);
                line(p, &[(19.8, 14.8), (19.8, 19.8), (14.8, 19.8)]);
            });
        }
        Icon::Grip => {
            paint_fill(w, color, &|p| {
                for &x in &[8.5, 15.5] {
                    for &y in &[5.5, 12.0, 18.5] {
                        ellipse_path(p, x, y, 1.7, 1.7, 10);
                    }
                }
            });
        }
        Icon::Eyedropper => {
            paint_stroke(w, stroke_w, color, &|p| {
                line(
                    p,
                    &[
                        (3.2, 20.8),
                        (6.8, 19.6),
                        (16.4, 10.0),
                        (14.0, 7.6),
                        (4.4, 17.2),
                        (3.2, 20.8),
                    ],
                );
                line(p, &[(12.4, 6.0), (18.0, 11.6)]);
                poly(p, &[(14.4, 7.2), (17.8, 3.8), (20.2, 6.2), (16.8, 9.6)]);
            });
        }
        Icon::Close => {
            paint_stroke(w, stroke_w * 1.15, color, &|p| {
                line(p, &[(6.0, 6.0), (18.0, 18.0)]);
                line(p, &[(18.0, 6.0), (6.0, 18.0)]);
            });
        }
    }
}
