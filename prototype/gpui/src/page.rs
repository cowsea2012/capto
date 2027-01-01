use crate::model::*;
use Tool::*;
use anyhow::{Result, ensure};
use cosmic_text::{Attrs, Buffer, Color, FontSystem, Metrics, Shaping, SwashCache};
use tiny_skia::{
    FillRule, FilterQuality, LineCap, LineJoin, Paint, PathBuilder, Pixmap, PixmapPaint, Rect,
    Stroke, Transform,
};

#[derive(Default)]
pub struct Edits {
    past: Vec<(Doc, usize)>,
    future: Vec<Doc>,
}
pub struct Page {
    pub base: Pixmap,
    pub png: Vec<u8>,
    pub doc: Doc,
    pub edits: Edits,
    fonts: Option<(FontSystem, SwashCache)>,
    pub session: uuid::Uuid,
}
impl Page {
    pub fn new(base: Pixmap, png: Vec<u8>) -> Self {
        Self {
            doc: Doc::new(base.width(), base.height()),
            base,
            png,
            edits: Edits::default(),
            fonts: None,
            session: uuid::Uuid::new_v4(),
        }
    }
    pub fn blank() -> Self {
        let mut pix = Pixmap::new(1200, 900).unwrap();
        pix.fill(tiny_skia::Color::WHITE);
        Self::new(pix, vec![])
    }
    pub fn decode(bytes: &[u8]) -> Result<Self> {
        ensure!(bytes.len() <= 256 * 1024 * 1024);
        let reader = image::ImageReader::new(std::io::Cursor::new(bytes)).with_guessed_format()?;
        let (w, h) = reader.into_dimensions()?;
        ensure!(allowed(w, h));
        let img = image::load_from_memory(bytes)?;
        let mut rgba = img.into_rgba8();
        for pixel in rgba.pixels_mut() {
            let a = pixel[3] as u16;
            for c in &mut pixel.0[..3] {
                *c = ((*c as u16 * a + 127) / 255) as u8;
            }
        }
        let png = if bytes.starts_with(b"\x89PNG\r\n\x1a\n") {
            bytes.to_vec()
        } else {
            vec![]
        };
        Ok(Self::new(
            Pixmap::from_vec(rgba.into_raw(), tiny_skia::IntSize::from_wh(w, h).unwrap()).unwrap(),
            png,
        ))
    }
    pub fn source_png(&mut self) -> Result<&[u8]> {
        if self.png.is_empty() {
            self.png = self.base.encode_png()?
        }
        Ok(&self.png)
    }
    pub fn can_undo(&self) -> bool {
        !self.edits.past.is_empty()
    }
    pub fn discard_redo(&mut self) {
        self.edits.future.clear()
    }
    pub fn can_redo(&self) -> bool {
        !self.edits.future.is_empty()
    }
    pub fn commit(&mut self, d: Doc) -> Result<bool> {
        if d == self.doc {
            return Ok(false);
        }
        d.validate()?;
        ensure!(serde_json::to_vec(&d)?.len() <= 32 * 1024 * 1024);
        self.push(d);
        self.edits.future.clear();
        Ok(true)
    }
    fn push(&mut self, d: Doc) {
        let bytes = serde_json::to_vec(&self.doc).map_or(usize::MAX, |v| v.len());
        self.edits
            .past
            .push((std::mem::replace(&mut self.doc, d), bytes));
        while self.edits.past.len() > 100
            || self.edits.past.iter().map(|e| e.1).sum::<usize>() > 32 * 1024 * 1024
        {
            self.edits.past.remove(0);
        }
    }
    pub fn undo(&mut self) {
        if let Some((d, _)) = self.edits.past.pop() {
            self.edits.future.push(std::mem::replace(&mut self.doc, d))
        }
    }
    pub fn redo(&mut self) {
        if let Some(d) = self.edits.future.pop() {
            self.push(d)
        }
    }
    pub fn raster(&mut self, preview: Option<&Doc>) -> Pixmap {
        let d = preview.unwrap_or(&self.doc);
        let r = d.crop;
        let mut out = Pixmap::new(r.width.ceil() as u32, r.height.ceil() as u32).unwrap();
        let clip = d.image_clip.unwrap_or(r).intersect(r);
        if d.image_clip.is_some() {
            out.fill(tiny_skia::Color::WHITE)
        }
        // Use pixel centres for both axes. A fractional crop can cover one
        // more destination column than source centres. Repeat its last
        // visible pixel, never a neighbour from the cropped-away region.
        let stride = out.width() as usize;
        let source_stride = self.base.width() as usize;
        let axis = |start: f64, end: f64, offset: f64, limit: usize, source: usize| {
            let first = (start.round() as usize).min(source - 1);
            let stop = (end.round() as usize).clamp(first + 1, source);
            let dest = ((start - offset).round() as usize).min(limit);
            let last = ((end - offset).ceil() as usize).min(limit);
            (first, stop, dest, last)
        };
        if clip.width > 0. && clip.height > 0. {
            let (x0, x1, left, right) = axis(clip.x, clip.b().x, r.x, stride, source_stride);
            let (y0, y1, top, bottom) = axis(
                clip.y,
                clip.b().y,
                r.y,
                out.height() as usize,
                self.base.height() as usize,
            );
            let len = (x1 - x0).min(right.saturating_sub(left));
            for row in top..bottom {
                let sy = (y0 + row - top).min(y1 - 1) * source_stride + x0;
                let dy = row * stride + left;
                let src = &self.base.pixels()[sy..sy + len];
                out.pixels_mut()[dy..dy + len].copy_from_slice(src);
                if let Some(&last) = src.last() {
                    out.pixels_mut()[dy + len..row * stride + right].fill(last)
                }
            }
        }
        for m in d.objects.iter().filter(|m| m.tool == Pixelate) {
            mosaic(&mut out, m.bounds().intersect(clip), r, m.style.width)
        }
        for m in d.objects.iter().filter(|m| m.tool != Pixelate) {
            let point = |q: P| ((q.x - r.x) as f32, (q.y - r.y) as f32);
            let a = point(m.points[0]);
            let b = point(*m.points.last().unwrap());
            let width = m.style.width as f32;
            let [red, g, blue, alpha] = m.style.color.bytes();
            let mut paint = Paint::default();
            paint.set_color_rgba8(red, g, blue, if m.tool == Highlight { 71 } else { alpha });
            match m.tool {
                Arrow => arrow(&mut out, a, b, width, &paint),
                Text | Stamp => {
                    let (fonts, cache) = self
                        .fonts
                        .get_or_insert_with(|| (FontSystem::new(), SwashCache::new()));
                    let f = m.style.font_size as f32;
                    let mut buf = Buffer::new(fonts, Metrics::new(f, f * 1.25));
                    let (x, y) = point(m.bounds().a());
                    if m.tool == Text && m.points.len() == 2 {
                        buf.set_size(
                            fonts,
                            Some(m.bounds().width as f32),
                            Some(m.bounds().height as f32),
                        )
                    }
                    let s = if m.tool == Stamp {
                        format!("{} {}", m.stamp, m.text)
                    } else {
                        m.text.clone()
                    };
                    buf.set_text(fonts, &s, &Attrs::new(), Shaping::Advanced);
                    buf.shape_until_scroll(fonts, false);
                    // Two passes keep memory independent of glyph coverage.
                    for outline in [true, false] {
                        buf.draw(
                            fonts,
                            cache,
                            Color::rgba(red, g, blue, alpha),
                            |i, j, _, _, c| {
                                let (i, j) = (i + x as i32, j + y as i32);
                                if outline {
                                    for (dx, dy) in [
                                        (0, 1),
                                        (1, 0),
                                        (-1, 0),
                                        (0, -1),
                                        (1, 1),
                                        (-1, -1),
                                        (1, -1),
                                        (-1, 1),
                                    ] {
                                        dot(
                                            &mut out,
                                            i + dx,
                                            j + dy,
                                            Color::rgba(255, 255, 255, c.a()),
                                        )
                                    }
                                } else {
                                    dot(&mut out, i, j, c)
                                }
                            },
                        );
                    }
                }
                _ => {
                    let mut path = PathBuilder::new();
                    let shape = matches!(m.tool, Rectangle | RoundedRectangle | Ellipse);
                    if shape {
                        let Some(rect) =
                            Rect::from_ltrb(a.0.min(b.0), a.1.min(b.1), a.0.max(b.0), a.1.max(b.1))
                        else {
                            continue;
                        };
                        match m.tool {
                            Ellipse => path.push_oval(rect),
                            RoundedRectangle => {
                                let (x, y, r, b) =
                                    (rect.left(), rect.top(), rect.right(), rect.bottom());
                                let n = 20f32.min(rect.width().min(rect.height()) / 4.);
                                path.move_to(x + n, y);
                                path.line_to(r - n, y);
                                path.quad_to(r, y, r, y + n);
                                path.line_to(r, b - n);
                                path.quad_to(r, b, r - n, b);
                                path.line_to(x + n, b);
                                path.quad_to(x, b, x, b - n);
                                path.line_to(x, y + n);
                                path.quad_to(x, y, x + n, y);
                                path.close()
                            }
                            _ => path.push_rect(rect),
                        }
                    } else {
                        path.move_to(a.0, a.1);
                        for q in &m.points[1..] {
                            let (x, y) = point(*q);
                            path.line_to(x, y)
                        }
                    }
                    if let Some(path) = path.finish() {
                        if shape && m.style.filled {
                            out.fill_path(
                                &path,
                                &paint,
                                FillRule::Winding,
                                Transform::identity(),
                                None,
                            )
                        } else {
                            let stroke = Stroke {
                                width: if m.tool == Highlight {
                                    width * 4.
                                } else {
                                    width
                                },
                                line_cap: if m.tool == Highlight {
                                    LineCap::Butt
                                } else {
                                    LineCap::Round
                                },
                                line_join: LineJoin::Round,
                                ..Default::default()
                            };
                            out.stroke_path(&path, &paint, &stroke, Transform::identity(), None)
                        }
                    }
                }
            }
        }
        if d.quarter_turns == 0 && out.width() == d.output_width && out.height() == d.output_height
        {
            return out;
        }
        let mut result = Pixmap::new(d.output_width, d.output_height).unwrap();
        let a = d.output(r.a());
        let dx = d.output(r.a() + p(1., 0.)) - a;
        let dy = d.output(r.a() + p(0., 1.)) - a;
        let t = Transform::from_row(
            dx.x as f32,
            dx.y as f32,
            dy.x as f32,
            dy.y as f32,
            a.x as f32,
            a.y as f32,
        );
        result.draw_pixmap(
            0,
            0,
            out.as_ref(),
            &PixmapPaint {
                quality: FilterQuality::Bilinear,
                ..Default::default()
            },
            t,
            None,
        );
        result
    }
    pub fn encode(&mut self, jpeg: bool) -> Result<Vec<u8>> {
        self.encode_with(jpeg, self.doc.jpeg_quality, self.doc.jpeg_background)
    }
    pub fn encode_with(&mut self, jpeg: bool, quality: f64, background: Ink) -> Result<Vec<u8>> {
        let pix = self.raster(None);
        if !jpeg {
            return Ok(pix.encode_png()?);
        }
        let bg = background.bytes();
        let mut data = Vec::with_capacity(pix.pixels().len() * 3);
        for c in pix.data().as_chunks::<4>().0 {
            for i in 0..3 {
                data.push(c[i] + ((255 - c[3] as u16) * bg[i] as u16 / 255) as u8)
            }
        }
        let mut bytes = vec![];
        image::codecs::jpeg::JpegEncoder::new_with_quality(
            &mut bytes,
            (quality * 100.).round() as u8,
        )
        .encode(
            &data,
            pix.width(),
            pix.height(),
            image::ExtendedColorType::Rgb8,
        )?;
        Ok(bytes)
    }
}
fn mosaic(out: &mut Pixmap, region: R, crop: R, width: f64) {
    if region.width <= 0. || region.height <= 0. {
        return;
    }
    let n = (width * 2.).max(4.) as usize;
    let stride = out.width() as usize;
    let a = region.a() - crop.a();
    let b = region.b() - crop.a();
    let right = (b.x.ceil() as usize).min(stride);
    let bottom = (b.y.ceil() as usize).min(out.height() as usize);
    let data = out.data_mut();
    for y in (a.y as usize..bottom).step_by(n) {
        for x in (a.x as usize..right).step_by(n) {
            let x1 = (x + n).min(right);
            let y1 = (y + n).min(bottom);
            let mut sum = [0u32; 4];
            for j in y..y1 {
                for c in data[4 * (stride * j + x)..4 * (stride * j + x1)]
                    .as_chunks::<4>()
                    .0
                {
                    for k in 0..4 {
                        sum[k] += c[k] as u32
                    }
                }
            }
            let avg = sum.map(|s| (s / ((x1 - x) * (y1 - y)) as u32) as u8);
            for j in y..y1 {
                data[4 * (stride * j + x)..4 * (stride * j + x1)]
                    .as_chunks_mut::<4>()
                    .0
                    .fill(avg)
            }
        }
    }
}
fn dot(p: &mut Pixmap, x: i32, y: i32, c: Color) {
    if x < 0 || y < 0 || x >= p.width() as i32 || y >= p.height() as i32 {
        return;
    }
    let n = y as usize * p.width() as usize + x as usize;
    let dst = &mut p.data_mut()[4 * n..4 * n + 4];
    let a = c.a() as u16;
    for (v, s) in dst.iter_mut().zip([c.r(), c.g(), c.b(), 255]) {
        *v = ((s as u16 * a + *v as u16 * (255 - a) + 127) / 255) as u8
    }
}
// Same tapered seven vertices as AnnotationInteraction.arrowPoints.
pub fn arrow(p: &mut Pixmap, a: (f32, f32), b: (f32, f32), width: f32, paint: &Paint) {
    if let Some(path) = arrow_path(a, b, width) {
        p.fill_path(&path, paint, FillRule::Winding, Transform::identity(), None)
    }
}
fn arrow_path(a: (f32, f32), b: (f32, f32), width: f32) -> Option<tiny_skia::Path> {
    let (dx, dy) = (b.0 - a.0, b.1 - a.1);
    let len = dx.hypot(dy);
    if len < 0.01 {
        return None;
    }
    let (u, v) = (dx / len, dy / len);
    let w = width.min(len / 6.);
    let neck = len - (len * 0.38).min((w * 4.2).max(18.));
    let mut path = PathBuilder::new();
    for (i, (t, d)) in [
        (0., 0.08),
        (neck, 0.65),
        (neck, 1.8),
        (len, 0.),
        (neck, -1.8),
        (neck, -0.65),
        (0., -0.08),
    ]
    .into_iter()
    .enumerate()
    {
        let (x, y) = (a.0 + u * t - v * d * w, a.1 + v * t + u * d * w);
        if i == 0 {
            path.move_to(x, y)
        } else {
            path.line_to(x, y)
        }
    }
    path.close();
    path.finish()
}

// Match ToolCursor.make(.arrow) on macOS, including its tip and layered strokes.
#[cfg(any(windows, test))]
pub fn arrow_pointer(size: u32, color: u32) -> (Pixmap, u32, u32) {
    let scale = size as f32 / 40.;
    let mut image = Pixmap::new(size, size).unwrap();
    let path = arrow_path((33., 4.), (7., 29.), 6.).unwrap();
    let transform = Transform::from_scale(scale, scale);
    let [_, r, g, b] = color.to_be_bytes();
    let mut paint = Paint::default();
    for (width, [red, green, blue]) in [(3.8, [255, 255, 255]), (1.8, [0, 0, 0]), (0.8, [r, g, b])]
    {
        paint.set_color_rgba8(red, green, blue, 255);
        let stroke = Stroke {
            width,
            line_join: LineJoin::Round,
            line_cap: LineCap::Round,
            ..Default::default()
        };
        image.stroke_path(&path, &paint, &stroke, transform, None);
    }
    image.fill_path(&path, &paint, FillRule::Winding, transform, None);
    (
        image,
        (7. * scale).round() as u32,
        (29. * scale).round() as u32,
    )
}
