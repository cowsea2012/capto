use crate::{model::*, page::Page, store};
use Tool::*;
use tiny_skia::Pixmap;
fn sample() -> Page {
    let mut base = Pixmap::new(128, 96).unwrap();
    base.fill(tiny_skia::Color::WHITE);
    Page::new(base, vec![])
}
fn shape(tool: Tool) -> Mark {
    let mut m = Mark::new(tool, p(14., 32.), Brush::default());
    m.points[1] = p(110., 68.);
    m
}
#[test]
fn transforms_and_arrow_threshold() {
    let mut d = Doc::new(300, 200);
    d.trim(R::new(p(10., 18.), p(266., 167.)));
    d.output_width = 533;
    d.output_height = 171;
    for _ in 0..4 {
        d.rotate(1);
        for zoom in [0.5, 1., 2.] {
            let a = p(52., 43.);
            let out = d.output(a);
            let screen = p(30. + out.x * zoom, 50. + out.y * zoom);
            let q = d.source(p((screen.x - 30.) / zoom, (screen.y - 50.) / zoom));
            assert!((a - q).length() < 1e-8);
            for distance in [7., 8.] {
                let b = d.source(out + p(distance / zoom, 0.));
                assert_eq!(
                    arrow_long_enough(((d.output(b) - out).length() * zoom * 1e6).round() / 1e6),
                    distance >= 8.
                )
            }
        }
    }
}
#[test]
fn history_and_image() {
    let mut page = sample();
    let mut d = page.doc.clone();
    d.objects.push(shape(Arrow));
    page.commit(d).unwrap();
    let r = page.raster(None);
    let pixel = r.pixel(62, 50).unwrap();
    assert_eq!(pixel.red(), 255);
    assert!(pixel.green() < 100);
    assert_eq!(Page::decode(&page.encode(false).unwrap()).unwrap().base, r);
    page.undo();
    assert_eq!(page.raster(None), page.base);
    page.redo();
    assert_eq!(page.raster(None), r);
    page.undo();
    let mut d = page.doc.clone();
    let mut text = Mark::new(Text, p(0., 0.), Brush::default());
    text.text = "澳門 A".into();
    d.objects.push(text);
    page.commit(d).unwrap();
    assert!(!page.can_redo());
    assert_ne!(page.raster(None), page.base)
}
#[test]
fn pixelate_blends_base_but_not_ink() {
    let mut page = sample();
    page.base.data_mut()[4 * (32 * 128 + 14)..][..3].fill(0);
    page.doc.objects.push(shape(Pixelate));
    let r = page.raster(None);
    let c = r.pixel(14, 32).unwrap();
    assert!(c.red() > 230 && c.red() < 255);
    assert_eq!(r.pixel(15, 32), Some(c));
    let mut fill = shape(Rectangle);
    fill.style.filled = true;
    page.doc.objects.insert(0, fill);
    assert_eq!(page.raster(None).pixel(18, 36).unwrap().green(), 41);
}
#[test]
fn rotated_pixel_and_jpeg_dimensions() {
    let mut page = sample();
    page.base.data_mut()[4 * (21 * 128 + 10)..][..3].fill(0);
    page.doc.trim(R::new(p(8., 20.), p(60., 80.)));
    page.doc.rotate(1);
    let pix = page.raster(None);
    assert_eq!((pix.width(), pix.height()), (60, 52));
    assert_eq!(pix.pixel(58, 2).unwrap().red(), 0);
    page.doc.output_width = 90;
    page.doc.output_height = 34;
    let jpg = image::load_from_memory(&page.encode(true).unwrap()).unwrap();
    assert_eq!((jpg.width(), jpg.height()), (90, 34));
}
#[test]
fn extension_does_not_reveal_cropped_pixels() {
    let mut page = sample();
    page.base.fill(tiny_skia::Color::BLACK);
    page.doc.trim(R::new(p(30., 10.), p(120., 80.)));
    let original = page.doc.clone();
    let mut d = original.clone();
    d.objects.push(shape(Line));
    d.expand(0);
    page.commit(d).unwrap();
    let r = page.raster(None);
    assert_eq!(r.pixel(2, 2).unwrap().red(), 255);
    assert_eq!(r.pixel(30, 2).unwrap().red(), 0);
    page.undo();
    assert_eq!(page.doc, original);
    page.redo();
    assert_eq!(page.raster(None), r)
}
#[test]
fn editable_package_and_rejected_paths() {
    let temp = tempfile::tempdir().unwrap();
    let mut page = sample();
    let mut m = shape(RoundedRectangle);
    m.shift(p(-35., 0.));
    page.doc.objects.push(m);
    page.doc.expand(0);
    let path = temp.path().join("work.capto");
    store::save(&mut page, &path).unwrap();
    assert!(store::save(&mut page, &path).is_err());
    let restored = store::open(&path).unwrap();
    assert_eq!(restored.doc, page.doc);
    assert_eq!(restored.png, page.png);
    let manifest = path.join("manifest.json");
    let original = std::fs::read_to_string(&manifest).unwrap();
    for bad in [
        original.replace("assets/original.png", "../outside.png"),
        original.replace("\"version\":2", "\"version\":1"),
    ] {
        std::fs::write(&manifest, bad).unwrap();
        assert!(store::open(&path).is_err())
    }
}
#[test]
fn draft_recovery_falls_back_to_last_commit() {
    let temp = tempfile::tempdir().unwrap();
    let mut page = sample();
    let root = temp.path();
    store::checkpoint(root, &mut page, None).unwrap();
    let mut draft = page.doc.clone();
    draft.objects.push(shape(Highlight));
    store::checkpoint(root, &mut page, Some(&draft)).unwrap();
    let dir = &store::recent(root)[0];
    assert_eq!(store::restore(dir).unwrap().doc, draft);
    std::fs::write(dir.join("current.json"), "{").unwrap();
    assert_eq!(store::restore(dir).unwrap().doc, page.doc)
}
#[test]
fn geometry_and_validation() {
    let mut page = sample();
    let mut mark = shape(Pen);
    mark.points.insert(1, p(40., 60.));
    mark.resize(1, p(120., 70.));
    assert!(mark.hit(p(120., 70.), 0.1));
    let mut invalid = page.doc.clone();
    invalid.objects = vec![mark.clone(), mark];
    assert!(page.commit(invalid).is_err());
    assert!(!page.can_undo());
    for t in [Line, Pen, Highlight, Rectangle, RoundedRectangle, Ellipse] {
        page.doc.objects = vec![shape(t)];
        assert_ne!(page.raster(None), page.base)
    }
}
#[test]
fn hollow_shape_leaves_text_clickable() {
    let mut frame = shape(RoundedRectangle);
    assert!(!frame.hit(p(64., 50.), 5.));
    assert!(frame.hit(p(64., 32.), 5.));
    frame.style.filled = true;
    assert!(frame.hit(p(64., 50.), 5.));
}
#[test]
fn fractional_crop_does_not_make_opaque_edges_translucent() {
    let mut page = Page::blank();
    page.doc.crop = R {
        x: 137.3428955078125,
        y: 153.50088500976562,
        width: 941.202880859375,
        height: 601.8851013183594,
    };
    page.doc.output_width = 657;
    page.doc.output_height = 420;
    for _ in 0..4 {
        let out = page.raster(None);
        assert!(out.pixels().iter().all(|c| c.alpha() == 255));
        page.doc.rotate(1)
    }
}

#[test]
fn upgrade_is_read_only_and_falls_back_to_matching_generation() {
    let tmp = tempfile::tempdir().unwrap();
    let old = tmp.path();
    let root = old.join("GPUI/Recovery");
    let mut page = sample();
    let id = page.doc.id;
    let current = old.join(format!("{id}.capto"));
    let previous = old.join(format!("{id}.previous.capto"));
    store::save(&mut page, &current).unwrap();
    store::save(&mut page, &previous).unwrap();
    assert_eq!(
        store::legacy_entries(old),
        [current.clone(), previous.clone()]
    );
    std::fs::write(current.join("document.json"), b"damaged").unwrap();
    let mut imported = store::resume(&root, &current).unwrap();
    assert_eq!(imported.doc, page.doc);
    imported.doc.name = "new".into();
    store::checkpoint(&root, &mut imported, None).unwrap();
    assert_eq!(
        store::restore(&store::recent(&root)[0]).unwrap().doc,
        imported.doc
    );
    assert_eq!(store::open(&previous).unwrap().doc, page.doc);
    assert_eq!(
        std::fs::read(current.join("document.json")).unwrap(),
        b"damaged"
    );
    assert!(store::audit(old).is_err());
    let wrong = old.join(format!("{}.previous.capto", uuid::Uuid::new_v4()));
    std::fs::rename(&previous, &wrong).unwrap();
    assert!(store::resume(&root, &wrong).is_err());
    assert!(store::resume(&root, &current).is_err());
    #[cfg(unix)]
    {
        std::os::unix::fs::symlink(&wrong, &previous).unwrap();
        assert!(!store::legacy_entries(old).contains(&previous));
    }
}

#[test]
fn paste_boundaries_preserve_annotation_undo_redo_and_branching() {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path();
    let mut swaps = crate::recovery::Replacements::default();
    let mut a = sample();
    let first = a.session;
    let mut edited = a.doc.clone();
    edited.objects.push(shape(Arrow));
    a.commit(edited.clone()).unwrap();
    let b = Page::blank();
    let second = b.session;
    swaps.paste(root, &mut a, b).unwrap();
    assert_eq!(a.base.width(), 1200);
    swaps.paste(root, &mut a, sample()).unwrap();
    swaps.travel(root, &mut a, true).unwrap();
    assert_eq!(a.session, second);
    swaps.travel(root, &mut a, true).unwrap();
    assert_eq!((a.session, &a.doc), (first, &edited));
    a.undo();
    assert!(a.doc.objects.is_empty());
    a.redo();
    assert_eq!(a.doc, edited);
    swaps.travel(root, &mut a, false).unwrap();
    assert_eq!(a.session, second);
    swaps.branch();
    assert!(!swaps.available(false));
    assert_eq!(store::recent(root).len(), 3);
}

#[test]
fn failed_paste_or_restore_never_replaces_the_canvas() {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path();
    let mut swaps = crate::recovery::Replacements::default();
    let mut page = sample();
    let old = page.session;
    let mut bad = sample();
    bad.doc.jpeg_quality = 2.;
    assert!(swaps.paste(root, &mut page, bad).is_err());
    assert_eq!(page.session, old);
    assert!(!swaps.available(true));
    swaps.paste(root, &mut page, sample()).unwrap();
    let new_id = page.session;
    std::fs::remove_file(root.join(old.to_string()).join("original.png")).unwrap();
    assert!(swaps.travel(root, &mut page, true).is_err());
    assert!(swaps.available(true));
    assert_eq!(page.session, new_id);
}

#[test]
fn recovery_preview_uses_composited_pixels_and_scaled_aspect_ratio() {
    let dir = tempfile::tempdir().unwrap();
    let mut page = Page::blank();
    page.doc.objects.push(shape(Arrow));
    store::checkpoint(dir.path(), &mut page, None).unwrap();
    let thumb =
        crate::recovery::thumbnail(dir.path(), &dir.path().join(page.session.to_string())).unwrap();
    assert_eq!(thumb.dimensions(), (309, 232));
    assert!(thumb.pixels().any(|c| c[0] < 230 && c[2] > 240));
}

#[test]
fn multiline_text_renders_on_both_lines_and_undo_is_one_step() {
    let mut page = sample();
    let mut m = Mark::new(
        Text,
        p(4., 4.),
        Brush {
            font_size: 24.,
            ..Default::default()
        },
    );
    m.text = "Mac\n第二行".into();
    assert!(m.bounds().height >= 60.);
    let mut d = page.doc.clone();
    d.objects.push(m);
    page.commit(d.clone()).unwrap();
    let pix = page.raster(None);
    let ink = |top: usize, bottom: usize| {
        pix.pixels()[top * 128..bottom * 128]
            .iter()
            .any(|px| px.green() < 160)
    };
    assert!(ink(4, 34) && ink(34, 64));
    page.undo();
    assert!(page.doc.objects.is_empty());
    page.redo();
    assert_eq!(page.doc, d);
}

#[test]
fn export_panel_applies_one_time_options_without_changing_project() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("renamed.jpg");
    let mut page = Page::new(Pixmap::new(16, 16).unwrap(), vec![]);
    let before = page.doc.clone();
    let mut options = crate::native::ImageExport {
        jpeg: true,
        quality: 1.,
        background: [1., 0., 0.],
        path: Some(path.clone()),
    };
    let bytes = serde_json::to_vec(&options).unwrap();
    assert!(store::finish_export(&mut page, &bytes, false).is_err());
    assert!(!path.exists());
    assert_eq!(
        store::finish_export(&mut page, &bytes, true).unwrap(),
        "renamed.jpg"
    );
    let color = image::open(&path).unwrap().to_rgb8().get_pixel(0, 0).0;
    assert!(color[0] > 250 && color[1] < 4 && color[2] < 4);
    options.jpeg = false;
    let png = dir.path().join("export.png");
    options.path = Some(png.clone());
    store::finish_export(&mut page, &serde_json::to_vec(&options).unwrap(), false).unwrap();
    assert_eq!(image::open(png).unwrap().to_rgba8().get_pixel(0, 0).0[3], 0);
    assert_eq!(page.doc, before);
    assert!(!page.can_undo());
}

#[test]
fn arrow_cursor_follows_mac_tip_color_and_dpi() {
    for (size, x, y) in [(40, 7, 29), (50, 9, 36), (60, 11, 44), (80, 14, 58)] {
        let (image, hx, hy) = crate::page::arrow_pointer(size, 0xf03b6a);
        assert_eq!((hx, hy), (x, y));
        assert!(image.pixel(x, y).unwrap().alpha() > 0);
        assert_eq!(image.pixel(size - 1, 0).unwrap().alpha(), 0);
        assert!(
            image
                .pixels()
                .iter()
                .any(|c| c.red() == 240 && c.green() == 59 && c.blue() == 106 && c.alpha() == 255)
        );
        assert!(
            image
                .pixels()
                .iter()
                .any(|c| c.alpha() > 0 && c.alpha() < 255)
        );
    }
}
