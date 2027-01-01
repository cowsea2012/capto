// Pixel buffers stay on disk between pastes. Only the editor's undo state travels
// with a session, so an undo can continue through edits made before the paste.
use super::*;
use anyhow::{Result, ensure};
use std::path::Path;

struct Parked {
    session: uuid::Uuid,
    id: uuid::Uuid,
    edits: page::Edits,
}
#[derive(Default)]
pub struct Replacements {
    past: Vec<Parked>,
    future: Vec<Parked>,
}
impl Replacements {
    pub fn available(&self, undo: bool) -> bool {
        if undo {
            !self.past.is_empty()
        } else {
            !self.future.is_empty()
        }
    }
    pub fn branch(&mut self) {
        self.future.clear()
    }
    pub fn paste(&mut self, root: &Path, current: &mut Page, mut next: Page) -> Result<()> {
        store::checkpoint(root, current, None)?;
        store::checkpoint(root, &mut next, None)?;
        current.discard_redo();
        self.branch();
        self.past.push(Self::park(current));
        if self.past.len() > 20 {
            self.past.remove(0);
        }
        *current = next;
        Ok(())
    }
    fn park(page: &mut Page) -> Parked {
        Parked {
            session: page.session,
            id: page.doc.id,
            edits: std::mem::take(&mut page.edits),
        }
    }
    pub fn travel(&mut self, root: &Path, current: &mut Page, undo: bool) -> Result<()> {
        let (from, to) = if undo {
            (&mut self.past, &mut self.future)
        } else {
            (&mut self.future, &mut self.past)
        };
        let Some(target) = from.last() else {
            anyhow::bail!("empty")
        };
        let mut next = store::restore(&root.join(target.session.to_string()))?;
        ensure!(next.doc.id == target.id);
        store::checkpoint(root, current, None)?;
        store::checkpoint(root, &mut next, None)?;
        next.edits = from.pop().unwrap().edits;
        to.push(Self::park(current));
        *current = next;
        Ok(())
    }
}
pub struct Card {
    pub path: PathBuf,
    pub label: (String, String),
    pub image: Option<Arc<RenderImage>>,
    pub loaded: bool,
}
pub fn thumbnail(root: &Path, path: &Path) -> Result<image::RgbaImage> {
    let mut page = store::resume(root, path)?;
    let pix = page.raster(None);
    let (w, h) = (pix.width(), pix.height());
    let mut pixels = image::RgbaImage::from_raw(w, h, pix.take()).unwrap();
    if w > 464 || h > 232 {
        let factor = (464.0 / w as f64).min(232.0 / h as f64);
        pixels = image::imageops::thumbnail(
            &pixels,
            ((w as f64 * factor).round() as u32).max(1),
            ((h as f64 * factor).round() as u32).max(1),
        );
    }
    for pixel in pixels.pixels_mut() {
        pixel.0.swap(0, 2)
    }
    Ok(pixels)
}
impl Lab {
    pub fn dismiss_history(&mut self, w: &mut Window) {
        self.loading = None;
        for card in self.history.drain(..) {
            if let Some(img) = card.image {
                let _ = w.drop_image(img);
            }
        }
    }
    pub fn show_history(&mut self, w: &mut Window, cx: &mut Context<Self>) {
        let Some(root) = self.root.clone() else {
            self.note(tr!("recovery.read_failed"));
            return;
        };
        let paths = store::work_list(&root);
        if paths.is_empty() {
            self.note(tr!("recovery.empty"));
            return;
        }
        self.history = paths
            .iter()
            .map(|path| Card {
                path: path.clone(),
                label: store::description(path)
                    .unwrap_or_else(|| (tr!("recovery.previous").into(), String::new())),
                image: None,
                loaded: false,
            })
            .collect();
        // One decode at a time. Dropping the task on dismissal cancels queued work.
        self.loading = Some(cx.spawn_in(w, async move |this, cx| {
            for (i, path) in paths.into_iter().enumerate() {
                let base = root.clone();
                let result = cx
                    .background_executor()
                    .spawn(async move { thumbnail(&base, &path).ok() })
                    .await;
                if this
                    .update(cx, |lab, cx| {
                        if let Some(card) = lab.history.get_mut(i) {
                            card.image = result.map(|pixels| {
                                Arc::new(RenderImage::new(vec![image::Frame::new(pixels)]))
                            });
                            card.loaded = true;
                            cx.notify();
                        }
                    })
                    .is_err()
                {
                    break;
                }
            }
        }));
    }
}
