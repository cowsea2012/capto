use anyhow::{Result, ensure};
use serde::{Deserialize, Serialize};
use std::collections::HashSet;
use uuid::Uuid;
#[derive(Clone, Copy, PartialEq, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Tool {
    Select,
    Arrow,
    Text,
    Rectangle,
    RoundedRectangle,
    Ellipse,
    Line,
    Pen,
    Highlight,
    Stamp,
    Pixelate,
    Crop,
}
use Tool::*;
#[derive(Clone, Copy, Default, PartialEq, Debug, Serialize, Deserialize)]
pub struct P {
    pub x: f64,
    pub y: f64,
}
pub fn p(x: f64, y: f64) -> P {
    P { x, y }
}
impl std::ops::Sub for P {
    type Output = P;
    fn sub(self, b: P) -> P {
        p(self.x - b.x, self.y - b.y)
    }
}
impl std::ops::Add for P {
    type Output = P;
    fn add(self, b: P) -> P {
        p(self.x + b.x, self.y + b.y)
    }
}
impl P {
    pub fn length(self) -> f64 {
        self.x.hypot(self.y)
    }
}
#[derive(Clone, Copy, PartialEq, Debug, Serialize, Deserialize)]
pub struct R {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}
impl R {
    pub fn new(a: P, b: P) -> Self {
        Self {
            x: a.x.min(b.x),
            y: a.y.min(b.y),
            width: (a.x - b.x).abs(),
            height: (a.y - b.y).abs(),
        }
    }
    pub fn a(self) -> P {
        p(self.x, self.y)
    }
    pub fn b(self) -> P {
        self.a() + p(self.width, self.height)
    }
    pub fn pad(self, n: f64) -> Self {
        Self::new(self.a() - p(n, n), self.b() + p(n, n))
    }
    pub fn contains(self, a: P) -> bool {
        a.x >= self.x && a.x <= self.b().x && a.y >= self.y && a.y <= self.b().y
    }
    pub fn intersect(self, r: R) -> Self {
        let a = p(self.x.max(r.x), self.y.max(r.y));
        let b = p(self.b().x.min(r.b().x), self.b().y.min(r.b().y));
        if b.x <= a.x || b.y <= a.y {
            Self::new(P::default(), P::default())
        } else {
            Self::new(a, b)
        }
    }
}
#[derive(Clone, Copy, PartialEq, Debug, Serialize, Deserialize)]
pub struct Ink {
    pub r: f64,
    pub g: f64,
    pub b: f64,
    pub a: f64,
}
impl Ink {
    pub fn rgb(c: u32) -> Self {
        let ch = |s: u32| ((c >> s) & 255) as f64 / 255.;
        Self {
            r: ch(16),
            g: ch(8),
            b: ch(0),
            a: 1.,
        }
    }
    pub fn bytes(self) -> [u8; 4] {
        [self.r, self.g, self.b, self.a].map(|c| (c * 255.).round() as u8)
    }
    pub fn valid(self) -> bool {
        [self.r, self.g, self.b, self.a]
            .iter()
            .all(|v| (0. ..=1.).contains(v))
    }
}
#[derive(Clone, Copy, PartialEq, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Brush {
    pub color: Ink,
    pub width: f64,
    pub font_size: f64,
    pub filled: bool,
}
impl Brush {
    pub fn valid(self) -> bool {
        self.color.valid()
            && (1. ..=256.).contains(&self.width)
            && (0.1..=512.).contains(&self.font_size)
    }
}
impl Default for Brush {
    fn default() -> Self {
        Self {
            color: Ink::rgb(0xff296e),
            width: 6.,
            font_size: 32.,
            filled: false,
        }
    }
}
#[derive(Clone, PartialEq, Debug, Serialize, Deserialize)]
pub struct Mark {
    pub id: Uuid,
    pub tool: Tool,
    pub points: Vec<P>,
    pub style: Brush,
    pub text: String,
    pub stamp: String,
}
impl Mark {
    pub fn new(tool: Tool, a: P, style: Brush) -> Self {
        Self {
            id: Uuid::new_v4(),
            tool,
            points: if tool == Text { vec![a] } else { vec![a, a] },
            style,
            text: String::new(),
            stamp: "✓".into(),
        }
    }
    pub fn bounds(&self) -> R {
        let mut a = self.points[0];
        let mut b = a;
        for q in &self.points {
            a = p(a.x.min(q.x), a.y.min(q.y));
            b = p(b.x.max(q.x), b.y.max(q.y))
        }
        if self.points.len() == 1 {
            let f = self.style.font_size;
            let cols = self
                .text
                .lines()
                .map(|l| {
                    l.chars()
                        .map(|c| if c.is_ascii() { 0.59 } else { 1. })
                        .sum::<f64>()
                })
                .fold(1., f64::max);
            b = a + p(
                f * (cols + if self.tool == Stamp { 2. } else { 0. }),
                f * 1.3 * self.text.lines().count().max(1) as f64,
            )
        }
        R::new(a, b)
    }
    pub fn extent(&self) -> R {
        self.bounds().pad(
            self.style.width
                * match self.tool {
                    Highlight => 2.,
                    Arrow => 1.8,
                    Text | Stamp => 0.,
                    _ => 0.5,
                },
        )
    }
    pub fn handles(&self) -> [P; 2] {
        if matches!(self.tool, Arrow | Line) {
            [self.points[0], self.points[1]]
        } else {
            let r = self.bounds();
            [r.a(), r.b()]
        }
    }
    pub fn hit(&self, q: P, t: f64) -> bool {
        // An unfilled outline must not intercept clicks on text inside it.
        if matches!(self.tool, Rectangle | RoundedRectangle | Ellipse) {
            let r = self.bounds();
            let pad = t + self.style.width / 2.;
            if self.tool == Ellipse {
                let dx = q.x - r.x - r.width / 2.;
                let dy = q.y - r.y - r.height / 2.;
                let within =
                    |n: f64| (dx / (r.width / 2. + n)).hypot(dy / (r.height / 2. + n)) <= 1.;
                return within(pad)
                    && (self.style.filled || r.width.min(r.height) <= 2. * pad || !within(-pad));
            }
            return r.pad(pad).contains(q)
                && (self.style.filled
                    || r.width.min(r.height) <= 2. * pad
                    || !r.pad(-pad).contains(q));
        }
        if !matches!(self.tool, Arrow | Line | Pen | Highlight) {
            return self.bounds().pad(t).contains(q);
        }
        self.points.windows(2).any(|pair| {
            let d = pair[1] - pair[0];
            let v = q - pair[0];
            let f = ((d.x * v.x + d.y * v.y) / (d.x * d.x + d.y * d.y).max(1e-10)).clamp(0., 1.);
            (v - p(d.x * f, d.y * f)).length()
                <= t + self.style.width * if self.tool == Highlight { 2. } else { 1. }
        })
    }
    pub fn shift(&mut self, d: P) {
        for q in &mut self.points {
            *q = *q + d
        }
    }
    pub fn resize(&mut self, i: usize, q: P) {
        if matches!(self.tool, Line | Arrow) {
            self.points[i] = q;
            return;
        }
        let ends = self.handles();
        let anchor = ends[1 - i];
        let old = ends[i] - anchor;
        let delta = q - anchor;
        if self.tool == Text {
            let r = R::new(q, anchor);
            if r.width >= 8. && r.height >= 8. {
                self.points = vec![r.a(), r.b()]
            };
            return;
        }
        for v in &mut self.points {
            let d = *v - anchor;
            *v = anchor
                + p(
                    if old.x == 0. {
                        0.
                    } else {
                        d.x * delta.x / old.x
                    },
                    if old.y == 0. {
                        0.
                    } else {
                        d.y * delta.y / old.y
                    },
                )
        }
    }
    pub fn validate(&self) -> Result<()> {
        ensure!(
            !matches!(self.tool, Select | Crop)
                && (1..=100000).contains(&self.points.len())
                && (matches!(self.tool, Text | Stamp) || self.points.len() >= 2)
        );
        ensure!(
            self.points
                .iter()
                .all(|v| v.x.abs() < 1e6 && v.y.abs() < 1e6)
                && self.text.chars().count() <= 10000
                && self.stamp.len() <= 1024
        );
        ensure!(self.style.valid());
        if self.tool == Text && self.points.len() == 2 {
            let b = self.bounds();
            ensure!((8. ..=16000.).contains(&b.width) && (8. ..=16000.).contains(&b.height))
        }
        Ok(())
    }
}
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Doc {
    pub id: Uuid,
    pub name: String,
    pub source_width: u32,
    pub source_height: u32,
    pub objects: Vec<Mark>,
    pub crop: R,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub image_clip: Option<R>,
    pub quarter_turns: u8,
    pub output_width: u32,
    pub output_height: u32,
    pub jpeg_quality: f64,
    pub jpeg_background: Ink,
}
pub fn allowed(w: u32, h: u32) -> bool {
    (1..=16000).contains(&w) && (1..=16000).contains(&h) && w * h <= 40_000_000
}
impl Doc {
    pub fn new(w: u32, h: u32) -> Self {
        Self {
            id: Uuid::new_v4(),
            name: tr!("model.untitled").into(),
            source_width: w,
            source_height: h,
            output_width: w,
            output_height: h,
            objects: vec![],
            crop: R::new(P::default(), p(w.into(), h.into())),
            image_clip: None,
            quarter_turns: 0,
            jpeg_quality: 0.9,
            jpeg_background: Ink::rgb(0xffffff),
        }
    }
    pub fn validate(&self) -> Result<()> {
        ensure!(
            allowed(self.source_width, self.source_height)
                && allowed(self.output_width, self.output_height)
                && self.quarter_turns < 4
        );
        let r = self.crop;
        ensure!(
            r.x.abs() < 1e6
                && r.y.abs() < 1e6
                && r.width >= 1.
                && r.height >= 1.
                && allowed(r.width.ceil() as u32, r.height.ceil() as u32)
        );
        let clip = self.image_clip.unwrap_or(r);
        ensure!(
            clip.x >= 0.
                && clip.y >= 0.
                && clip.width >= 0.
                && clip.height >= 0.
                && clip.b().x <= self.source_width as f64 + 0.001
                && clip.b().y <= self.source_height as f64 + 0.001
        );
        ensure!(
            (0. ..=1.).contains(&self.jpeg_quality)
                && self.jpeg_background.valid()
                && self.objects.len() <= 10000
        );
        let mut ids = HashSet::new();
        for o in &self.objects {
            ensure!(ids.insert(o.id));
            o.validate()?
        }
        Ok(())
    }
    fn rotated(&self) -> P {
        let r = self.crop;
        if self.quarter_turns % 2 == 1 {
            p(r.height, r.width)
        } else {
            p(r.width, r.height)
        }
    }
    fn ratio(&self) -> P {
        let r = self.rotated();
        p(
            self.output_width as f64 / r.x,
            self.output_height as f64 / r.y,
        )
    }
    pub fn output(&self, q: P) -> P {
        let r = self.crop;
        let P { x, y } = q - r.a();
        let s = self.ratio();
        let v = match self.quarter_turns {
            1 => p(r.height - y, x),
            2 => p(r.width - x, r.height - y),
            3 => p(y, r.width - x),
            _ => p(x, y),
        };
        p(v.x * s.x, v.y * s.y)
    }
    pub fn source(&self, q: P) -> P {
        let r = self.crop;
        let s = self.ratio();
        let (x, y) = (q.x / s.x, q.y / s.y);
        r.a()
            + match self.quarter_turns {
                1 => p(y, r.height - x),
                2 => p(r.width - x, r.height - y),
                3 => p(r.width - y, x),
                _ => p(x, y),
            }
    }
    pub fn rotate(&mut self, n: u8) {
        self.quarter_turns = (self.quarter_turns + n) % 4;
        if n % 2 == 1 {
            std::mem::swap(&mut self.output_width, &mut self.output_height)
        }
    }
    fn set_region(&mut self, r: R) {
        let s = self.ratio();
        self.crop = r;
        let size = self.rotated();
        self.output_width = (size.x * s.x).round().max(1.) as u32;
        self.output_height = (size.y * s.y).round().max(1.) as u32
    }
    pub fn trim(&mut self, r: R) {
        let r = self.crop.intersect(r);
        if r.width >= 1. && r.height >= 1. {
            self.set_region(r);
            self.image_clip = self.image_clip.map(|c| c.intersect(r))
        }
    }
    pub fn expand(&mut self, i: usize) {
        let o = &self.objects[i];
        if o.tool == Pixelate {
            return;
        }
        let r = o.extent();
        let c = self.crop;
        if c.contains(r.a()) && c.contains(r.b()) {
            return;
        }
        self.image_clip.get_or_insert(c);
        self.set_region(R::new(
            p(c.x.min(r.x).floor(), c.y.min(r.y).floor()),
            p(c.b().x.max(r.b().x).ceil(), c.b().y.max(r.b().y).ceil()),
        ))
    }
}
pub fn arrow_long_enough(screen_distance: f64) -> bool {
    screen_distance >= 8.
}
