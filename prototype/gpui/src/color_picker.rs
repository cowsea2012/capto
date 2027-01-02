use crate::{
    icons::{Icon, icon, make_tooltip},
    input::TextInput,
    model::{Brush, Ink},
};
use gpui::{prelude::*, *};
use std::{
    cell::Cell,
    rc::Rc,
    sync::{Arc, OnceLock},
};

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum PickerDrag {
    Sv,
    Hue,
}

#[derive(Default)]
pub struct ColorPicker {
    pub open: bool,
    pub eyedropper: bool,
    pub hover_color: Option<u32>,
    pub original: u32,
    pub selected_original: Option<(usize, Brush)>,
    pub h: f32,
    pub s: f32,
    pub v: f32,
    pub drag: Option<PickerDrag>,
    pub sv_bounds: Rc<Cell<Bounds<Pixels>>>,
    pub hue_bounds: Rc<Cell<Bounds<Pixels>>>,
    pub hex_input: Option<Entity<TextInput>>,
    pub sv_cache: Option<(u16, Arc<RenderImage>)>,
    pub syncing_hex: bool,
}

impl ColorPicker {
    pub fn rgb(&self) -> u32 {
        hsv_to_rgb(self.h, self.s, self.v)
    }

    pub fn set_rgb(&mut self, color: u32) {
        let (h, s, v) = rgb_to_hsv(color);
        if s > 0.001 {
            self.h = h;
        }
        self.s = s;
        self.v = v;
    }

    pub fn sv_image(&mut self, w: &mut Window) -> Arc<RenderImage> {
        let key = (self.h.rem_euclid(360.0) * 2.0).round() as u16;
        if let Some((cached, img)) = &self.sv_cache
            && *cached == key
        {
            return img.clone();
        }
        let img = build_sv_image(self.h);
        if let Some((_, old)) = self.sv_cache.replace((key, img.clone())) {
            let _ = w.drop_image(old);
        }
        img
    }

    pub fn drop_cache(&mut self, w: &mut Window) {
        if let Some((_, old)) = self.sv_cache.take() {
            let _ = w.drop_image(old);
        }
    }
}

pub fn format_hex(color: u32) -> String {
    format!("#{:06X}", color & 0xffffff)
}

pub fn parse_hex(raw: &str) -> Option<u32> {
    let s = raw.trim().strip_prefix('#').unwrap_or(raw.trim());
    match s.len() {
        6 => u32::from_str_radix(s, 16).ok(),
        3 => {
            let chars: Vec<char> = s.chars().collect();
            let expanded: String = chars.into_iter().flat_map(|c| [c, c]).collect();
            u32::from_str_radix(&expanded, 16).ok()
        }
        _ => None,
    }
}

pub fn rgb_channels(color: u32) -> (u8, u8, u8) {
    (
        ((color >> 16) & 255) as u8,
        ((color >> 8) & 255) as u8,
        (color & 255) as u8,
    )
}

pub fn rgb_to_hsv(color: u32) -> (f32, f32, f32) {
    let (r, g, b) = rgb_channels(color);
    let r = r as f32 / 255.0;
    let g = g as f32 / 255.0;
    let b = b as f32 / 255.0;
    let max = r.max(g).max(b);
    let min = r.min(g).min(b);
    let delta = max - min;
    let h = if delta < 1e-6 {
        0.0
    } else if (max - r).abs() < 1e-6 {
        60.0 * (((g - b) / delta).rem_euclid(6.0))
    } else if (max - g).abs() < 1e-6 {
        60.0 * (((b - r) / delta) + 2.0)
    } else {
        60.0 * (((r - g) / delta) + 4.0)
    };
    let s = if max < 1e-6 { 0.0 } else { delta / max };
    (h.rem_euclid(360.0), s.clamp(0.0, 1.0), max.clamp(0.0, 1.0))
}

pub fn hsv_to_rgb(h: f32, s: f32, v: f32) -> u32 {
    let h = h.rem_euclid(360.0);
    let s = s.clamp(0.0, 1.0);
    let v = v.clamp(0.0, 1.0);
    let c = v * s;
    let x = c * (1.0 - ((h / 60.0) % 2.0 - 1.0).abs());
    let m = v - c;
    let (r, g, b) = match (h / 60.0) as u32 {
        0 => (c, x, 0.0),
        1 => (x, c, 0.0),
        2 => (0.0, c, x),
        3 => (0.0, x, c),
        4 => (x, 0.0, c),
        _ => (c, 0.0, x),
    };
    let byte = |f: f32| ((f + m) * 255.0).round().clamp(0.0, 255.0) as u32;
    (byte(r) << 16) | (byte(g) << 8) | byte(b)
}

fn bgra_render_image(width: u32, height: u32, mut rgba: Vec<u8>) -> Arc<RenderImage> {
    for c in rgba.as_chunks_mut::<4>().0 {
        c.swap(0, 2);
    }
    let frame = image::Frame::new(image::RgbaImage::from_raw(width, height, rgba).unwrap());
    Arc::new(RenderImage::new(vec![frame]))
}

pub fn rainbow_wheel_image() -> Arc<RenderImage> {
    static IMG: OnceLock<Arc<RenderImage>> = OnceLock::new();
    IMG.get_or_init(|| {
        let size = 32u32;
        let mut bytes = vec![0u8; (size * size * 4) as usize];
        let center = (size as f32 - 1.0) * 0.5;
        let outer = 14.5f32;
        let inner = 6.2f32;
        for y in 0..size {
            for x in 0..size {
                let dx = x as f32 - center;
                let dy = y as f32 - center;
                let dist = dx.hypot(dy);
                let alpha_out = (outer - dist).clamp(0.0, 1.0);
                let alpha_in = (dist - inner).clamp(0.0, 1.0);
                let a = (alpha_out * alpha_in).clamp(0.0, 1.0);
                let angle = dy.atan2(dx).to_degrees().rem_euclid(360.0);
                let rgb = hsv_to_rgb(angle, 0.92, 1.0);
                let (r, g, b) = rgb_channels(rgb);
                let idx = ((y * size + x) * 4) as usize;
                bytes[idx] = (r as f32 * a).round() as u8;
                bytes[idx + 1] = (g as f32 * a).round() as u8;
                bytes[idx + 2] = (b as f32 * a).round() as u8;
                bytes[idx + 3] = (a * 255.0).round() as u8;
            }
        }
        bgra_render_image(size, size, bytes)
    })
    .clone()
}

pub fn hue_bar_image() -> Arc<RenderImage> {
    static IMG: OnceLock<Arc<RenderImage>> = OnceLock::new();
    IMG.get_or_init(|| {
        let w = 256u32;
        let h = 2u32;
        let mut bytes = vec![0u8; (w * h * 4) as usize];
        for x in 0..w {
            let hue = x as f32 / (w - 1) as f32 * 360.0;
            let (r, g, b) = rgb_channels(hsv_to_rgb(hue, 1.0, 1.0));
            for y in 0..h {
                let idx = ((y * w + x) * 4) as usize;
                bytes[idx] = r;
                bytes[idx + 1] = g;
                bytes[idx + 2] = b;
                bytes[idx + 3] = 255;
            }
        }
        bgra_render_image(w, h, bytes)
    })
    .clone()
}

fn build_sv_image(hue: f32) -> Arc<RenderImage> {
    let w = 128u32;
    let h = 80u32;
    let mut bytes = vec![0u8; (w * h * 4) as usize];
    for y in 0..h {
        let v = 1.0 - y as f32 / (h - 1) as f32;
        for x in 0..w {
            let s = x as f32 / (w - 1) as f32;
            let (r, g, b) = rgb_channels(hsv_to_rgb(hue, s, v));
            let idx = ((y * w + x) * 4) as usize;
            bytes[idx] = r;
            bytes[idx + 1] = g;
            bytes[idx + 2] = b;
            bytes[idx + 3] = 255;
        }
    }
    bgra_render_image(w, h, bytes)
}

pub fn sample_premultiplied_over_white(
    width: u32,
    height: u32,
    rgba: &[u8],
    x: i32,
    y: i32,
) -> Option<u32> {
    if x < 0 || y < 0 || x as u32 >= width || y as u32 >= height {
        return None;
    }
    let idx = ((y as u32 * width + x as u32) * 4) as usize;
    let px = rgba.get(idx..idx + 4)?;
    let a = px[3] as u16;
    let inv = 255 - a;
    let r = (px[0] as u16 + inv).min(255) as u32;
    let g = (px[1] as u16 + inv).min(255) as u32;
    let b = (px[2] as u16 + inv).min(255) as u32;
    Some((r << 16) | (g << 8) | b)
}

impl crate::Lab {
    pub(crate) fn current_ink_rgb(&self) -> u32 {
        let [r, g, b, _] = self.brush.color.bytes();
        u32::from_be_bytes([0, r, g, b])
    }

    pub(crate) fn toggle_color_picker(&mut self, w: &mut Window, cx: &mut Context<Self>) {
        if self.picker.open {
            self.close_color_picker(true, w, cx);
            return;
        }
        if self.session.running() || self.busy || !self.history.is_empty() {
            return;
        }
        let current = self.current_ink_rgb();
        self.picker.open = true;
        self.picker.eyedropper = false;
        self.picker.hover_color = None;
        self.picker.original = current;
        self.picker.selected_original = self.selected.map(|i| (i, self.page.doc.objects[i].style));
        self.picker.set_rgb(current);
        let hex_text = format_hex(current);
        let input = cx.new(|cx| TextInput::compact_hex(hex_text, cx));
        cx.observe(&input, |s, input, cx| {
            if s.picker.syncing_hex || !s.picker.open {
                return;
            }
            let text = input.read(cx).content.clone();
            if let Some(rgb) = parse_hex(&text)
                && rgb != s.picker.rgb()
            {
                s.picker.set_rgb(rgb);
                s.preview_picker_color(rgb, cx);
            }
        })
        .detach();
        self.picker.hex_input = Some(input);
        cx.notify();
    }

    pub(crate) fn preview_picker_color(&mut self, color: u32, cx: &mut Context<Self>) {
        self.brush.color = Ink::rgb(color);
        self.sync_live_text_style(cx);
        if let Some((i, _)) = self.picker.selected_original
            && i < self.page.doc.objects.len()
        {
            let mut copy = self.page.doc.clone();
            copy.objects[i].style.color = self.brush.color;
            self.preview = Some(copy);
            self.dirty = true;
        }
        cx.notify();
    }

    pub(crate) fn sync_picker_hex(&mut self, cx: &mut Context<Self>) {
        if let Some(input) = self.picker.hex_input.clone() {
            let text = format_hex(self.picker.rgb());
            self.picker.syncing_hex = true;
            input.update(cx, |inp, cx| inp.set_content(text, cx));
            self.picker.syncing_hex = false;
        }
    }

    pub(crate) fn close_color_picker(
        &mut self,
        commit: bool,
        w: &mut Window,
        cx: &mut Context<Self>,
    ) {
        if !self.picker.open && !self.picker.eyedropper {
            return;
        }
        let chosen = if commit {
            self.picker.rgb()
        } else {
            self.picker.original
        };
        let selected_orig = self.picker.selected_original.take();
        self.picker.open = false;
        self.picker.eyedropper = false;
        self.picker.hover_color = None;
        self.picker.drag = None;
        self.picker.hex_input = None;
        self.picker.drop_cache(w);
        self.preview = None;
        self.dirty = true;

        self.brush.color = Ink::rgb(chosen);
        self.sync_live_text_style(cx);
        if commit && chosen != self.picker.original {
            if let Some((i, _)) = selected_orig
                && i < self.page.doc.objects.len()
            {
                let mut m = self.page.doc.objects[i].clone();
                m.style.color = self.brush.color;
                self.apply(i, m);
            }
            if !self.failed {
                self.remember_style();
                self.note(tr_format!("view.custom_color_applied", format_hex(chosen)));
            }
        } else if !commit {
            if let Some((_, orig_brush)) = selected_orig {
                self.brush = orig_brush;
            }
            self.note(tr!("main.cancelled"));
        }
        self.focus.focus(w, cx);
        cx.notify();
    }

    pub(crate) fn start_eyedropper(&mut self, cx: &mut Context<Self>) {
        self.picker.eyedropper = true;
        self.picker.hover_color = None;
        self.note(tr!("view.eyedropper_help"));
        cx.notify();
    }

    pub(crate) fn sample_canvas_at(&self, position: Point<Pixels>) -> Option<u32> {
        let (ox, oy) = self.origin.get();
        let x = ((f32::from(position.x) - ox) / self.scale).floor() as i32;
        let y = ((f32::from(position.y) - oy) / self.scale).floor() as i32;
        let (w, h, ref bytes) = self.raster_cache;
        sample_premultiplied_over_white(w, h, bytes, x, y)
    }

    pub(crate) fn update_picker_drag(&mut self, position: Point<Pixels>, cx: &mut Context<Self>) {
        let Some(drag) = self.picker.drag else {
            return;
        };
        match drag {
            PickerDrag::Sv => {
                let b = self.picker.sv_bounds.get();
                if f32::from(b.size.width) > 1.0 && f32::from(b.size.height) > 1.0 {
                    let s = ((f32::from(position.x - b.origin.x)) / f32::from(b.size.width))
                        .clamp(0.0, 1.0);
                    let v = 1.0
                        - ((f32::from(position.y - b.origin.y)) / f32::from(b.size.height))
                            .clamp(0.0, 1.0);
                    self.picker.s = s;
                    self.picker.v = v;
                }
            }
            PickerDrag::Hue => {
                let b = self.picker.hue_bounds.get();
                if f32::from(b.size.width) > 1.0 {
                    let t = ((f32::from(position.x - b.origin.x)) / f32::from(b.size.width))
                        .clamp(0.0, 1.0);
                    self.picker.h = t * 359.9;
                }
            }
        }
        let rgb = self.picker.rgb();
        self.sync_picker_hex(cx);
        self.preview_picker_color(rgb, cx);
    }

    pub(crate) fn color_popover(
        &mut self,
        w: &mut Window,
        cx: &mut Context<Self>,
    ) -> Stateful<Div> {
        let sv_img = self.picker.sv_image(w);
        let hue_img = hue_bar_image();
        let sv_bounds = self.picker.sv_bounds.clone();
        let hue_bounds = self.picker.hue_bounds.clone();
        let chosen = self.picker.rgb();
        let orig = self.picker.original;
        let (r, g, b) = rgb_channels(chosen);
        let pure_hue = hsv_to_rgb(self.picker.h, 1.0, 1.0);
        let sv_x = (self.picker.s * 238.0).clamp(0.0, 238.0);
        let sv_y = ((1.0 - self.picker.v) * 140.0).clamp(0.0, 140.0);
        let hue_x = ((self.picker.h / 360.0) * 238.0).clamp(0.0, 238.0);
        let hex_input = self.picker.hex_input.clone();

        div()
            .id("color-popover-panel")
            .absolute()
            .left(px(12.0))
            .bottom(px(16.0))
            .w(px(262.0))
            .p(px(12.0))
            .rounded(px(13.0))
            .bg(rgb(0x1e242e))
            .border_1()
            .border_color(rgb(0x3a4456))
            .shadow_lg()
            .flex()
            .flex_col()
            .gap(px(10.0))
            .on_mouse_down(MouseButton::Left, |_, _, cx| cx.stop_propagation())
            // Header
            .child(
                div()
                    .flex()
                    .items_center()
                    .justify_between()
                    .child(
                        div()
                            .text_size(px(12.5))
                            .font_weight(FontWeight::BOLD)
                            .text_color(rgb(0xeef3fa))
                            .child(tr!("view.custom_color")),
                    )
                    .child(
                        div()
                            .flex()
                            .items_center()
                            .gap(px(5.0))
                            .child(
                                div()
                                    .id("picker-eyedropper")
                                    .size(px(26.0))
                                    .rounded(px(6.0))
                                    .bg(rgb(0x28303e))
                                    .border_1()
                                    .border_color(rgb(0x384254))
                                    .flex()
                                    .items_center()
                                    .justify_center()
                                    .cursor_pointer()
                                    .hover(|d| d.bg(rgb(0x344054)).border_color(rgb(0x5ea9ff)))
                                    .tooltip(make_tooltip(tr!("view.eyedropper"), None))
                                    .on_mouse_down(
                                        MouseButton::Left,
                                        cx.listener(|s, _, _, cx| {
                                            cx.stop_propagation();
                                            s.start_eyedropper(cx);
                                        }),
                                    )
                                    .child(icon(Icon::Eyedropper, 14.0, 0xd7e2f0)),
                            )
                            .child(
                                div()
                                    .id("picker-close")
                                    .size(px(26.0))
                                    .rounded(px(6.0))
                                    .bg(rgb(0x28303e))
                                    .border_1()
                                    .border_color(rgb(0x384254))
                                    .flex()
                                    .items_center()
                                    .justify_center()
                                    .cursor_pointer()
                                    .hover(|d| d.bg(rgb(0x344054)).border_color(rgb(0x5ea9ff)))
                                    .tooltip(make_tooltip(tr!("main.cancel"), Some("Esc".into())))
                                    .on_mouse_down(
                                        MouseButton::Left,
                                        cx.listener(|s, _, w, cx| {
                                            cx.stop_propagation();
                                            s.close_color_picker(false, w, cx);
                                        }),
                                    )
                                    .child(icon(Icon::Close, 13.0, 0xd7e2f0)),
                            ),
                    ),
            )
            // 2D SV Canvas
            .child(
                div()
                    .id("picker-sv")
                    .relative()
                    .w(px(238.0))
                    .h(px(140.0))
                    .rounded(px(8.0))
                    .overflow_hidden()
                    .border_1()
                    .border_color(rgba(0xffffff22))
                    .cursor(CursorStyle::Crosshair)
                    .on_mouse_down(
                        MouseButton::Left,
                        cx.listener(|s, e: &MouseDownEvent, _, cx| {
                            cx.stop_propagation();
                            s.picker.drag = Some(PickerDrag::Sv);
                            s.update_picker_drag(e.position, cx);
                        }),
                    )
                    .child(
                        canvas(
                            move |b, _, _| sv_bounds.set(b),
                            move |b, _, w, _| {
                                let _ = w.paint_image(b, b, Default::default(), sv_img, 0, false);
                            },
                        )
                        .size_full(),
                    )
                    .child(
                        div()
                            .absolute()
                            .left(px(sv_x - 8.0))
                            .top(px(sv_y - 8.0))
                            .size(px(16.0))
                            .rounded_full()
                            .bg(rgb(chosen))
                            .border_2()
                            .border_color(white())
                            .shadow_md(),
                    ),
            )
            // Hue Bar
            .child(
                div()
                    .id("picker-hue")
                    .relative()
                    .w(px(238.0))
                    .h(px(16.0))
                    .flex()
                    .items_center()
                    .cursor_pointer()
                    .on_mouse_down(
                        MouseButton::Left,
                        cx.listener(|s, e: &MouseDownEvent, _, cx| {
                            cx.stop_propagation();
                            s.picker.drag = Some(PickerDrag::Hue);
                            s.update_picker_drag(e.position, cx);
                        }),
                    )
                    .child(
                        div()
                            .w_full()
                            .h(px(12.0))
                            .rounded_full()
                            .overflow_hidden()
                            .border_1()
                            .border_color(rgba(0xffffff26))
                            .child(
                                canvas(
                                    move |b, _, _| hue_bounds.set(b),
                                    move |b, _, w, _| {
                                        let _ = w.paint_image(
                                            b,
                                            b,
                                            Default::default(),
                                            hue_img,
                                            0,
                                            false,
                                        );
                                    },
                                )
                                .size_full(),
                            ),
                    )
                    .child(
                        div()
                            .absolute()
                            .left(px(hue_x - 8.0))
                            .top(px(0.0))
                            .size(px(16.0))
                            .rounded_full()
                            .bg(rgb(pure_hue))
                            .border_2()
                            .border_color(white())
                            .shadow_md(),
                    ),
            )
            // Split Preview + HEX input
            .child(
                div()
                    .flex()
                    .items_center()
                    .gap(px(8.0))
                    .child(
                        div()
                            .size(px(30.0))
                            .rounded(px(7.0))
                            .overflow_hidden()
                            .border_1()
                            .border_color(rgba(0xffffff38))
                            .flex()
                            .flex_none()
                            .child(div().flex_1().h_full().bg(rgb(orig)))
                            .child(div().flex_1().h_full().bg(rgb(chosen))),
                    )
                    .child(
                        div()
                            .flex_1()
                            .h(px(30.0))
                            .px(px(8.0))
                            .rounded(px(7.0))
                            .bg(rgb(0x13171f))
                            .border_1()
                            .border_color(rgb(0x3c475a))
                            .flex()
                            .items_center()
                            .gap(px(6.0))
                            .child(
                                div()
                                    .text_size(px(9.5))
                                    .font_weight(FontWeight::BOLD)
                                    .text_color(rgb(0x7e8ca1))
                                    .child("HEX"),
                            )
                            .when_some(hex_input, |d, inp| d.child(div().flex_1().child(inp))),
                    ),
            )
            // R / G / B readouts
            .child(
                div()
                    .flex()
                    .gap(px(6.0))
                    .children([("R", r), ("G", g), ("B", b)].map(|(ch, val)| {
                        div()
                            .flex_1()
                            .h(px(26.0))
                            .px(px(7.0))
                            .rounded(px(6.0))
                            .bg(rgb(0x13171f))
                            .border_1()
                            .border_color(rgb(0x2d3544))
                            .flex()
                            .items_center()
                            .justify_between()
                            .text_size(px(11.0))
                            .text_color(rgb(0xdce5f2))
                            .child(
                                div()
                                    .text_size(px(9.5))
                                    .font_weight(FontWeight::BOLD)
                                    .text_color(rgb(0x7a889e))
                                    .child(ch),
                            )
                            .child(val.to_string())
                    })),
            )
            // Footer
            .child(
                div()
                    .flex()
                    .items_center()
                    .justify_between()
                    .pt(px(6.0))
                    .border_t_1()
                    .border_color(rgb(0x2b3342))
                    .child(
                        div()
                            .text_size(px(10.5))
                            .text_color(rgb(0x8896aa))
                            .child(tr!("view.custom_color_hint")),
                    )
                    .child(
                        div()
                            .id("picker-done")
                            .h(px(26.0))
                            .px(px(12.0))
                            .rounded(px(6.0))
                            .bg(rgb(0x4da3ff))
                            .text_color(rgb(0x08182b))
                            .text_size(px(11.5))
                            .font_weight(FontWeight::BOLD)
                            .flex()
                            .items_center()
                            .justify_center()
                            .cursor_pointer()
                            .hover(|d| d.bg(rgb(0x6ab4ff)))
                            .on_mouse_down(
                                MouseButton::Left,
                                cx.listener(|s, _, w, cx| {
                                    cx.stop_propagation();
                                    s.close_color_picker(true, w, cx);
                                }),
                            )
                            .child(tr!("view.done")),
                    ),
            )
    }
}

#[cfg(test)]
mod tests {
    use super::{hsv_to_rgb, parse_hex, rgb_channels, rgb_to_hsv, sample_premultiplied_over_white};

    #[test]
    fn hsv_rgb_roundtrip_preserves_colors() {
        for color in [
            0xff296e, 0x1674dd, 0x10b981, 0xff932c, 0xfacc15, 0x8b5cf6, 0xffffff, 0x090b0f,
            0x000000, 0x7f7f7f,
        ] {
            let (h, s, v) = rgb_to_hsv(color);
            let out = hsv_to_rgb(h, s, v);
            let (r1, g1, b1) = rgb_channels(color);
            let (r2, g2, b2) = rgb_channels(out);
            assert!(r1.abs_diff(r2) <= 1 && g1.abs_diff(g2) <= 1 && b1.abs_diff(b2) <= 1);
        }
    }

    #[test]
    fn hex_parsing_handles_short_full_and_invalid() {
        assert_eq!(parse_hex("#ff296e"), Some(0xff296e));
        assert_eq!(parse_hex("8B5CF6"), Some(0x8b5cf6));
        assert_eq!(parse_hex("#f0a"), Some(0xff00aa));
        assert_eq!(parse_hex("  09f "), Some(0x0099ff));
        assert_eq!(parse_hex("#12345"), None);
        assert_eq!(parse_hex("zzzzzz"), None);
    }

    #[test]
    fn premultiplied_sampling_composites_over_white() {
        // 50% red premultiplied: r=128, g=0, b=0, a=128 -> over white = (255, 127, 127)
        let bytes = vec![128, 0, 0, 128];
        assert_eq!(
            sample_premultiplied_over_white(1, 1, &bytes, 0, 0),
            Some(0xff7f7f)
        );
        assert_eq!(sample_premultiplied_over_white(1, 1, &bytes, 1, 0), None);
    }
}
