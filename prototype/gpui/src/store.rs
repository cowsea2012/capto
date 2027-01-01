// Shared .capto exchange and private, per-session crash recovery.
use crate::{model::Doc, page::Page};
use anyhow::{Context, Result, ensure};
use serde::{Deserialize, Serialize};
use std::{
    fs,
    io::{Read, Write},
    path::{Path, PathBuf},
    time::SystemTime,
};
use tempfile::NamedTempFile;
use uuid::Uuid;
const SOURCE: &str = "assets/original.png";
const DOC_LIMIT: usize = 32 * 1024 * 1024;
const IMG_LIMIT: usize = 256 * 1024 * 1024;
#[derive(Serialize, Deserialize)]
struct Manifest {
    version: u8,
    #[serde(rename = "documentID")]
    document_id: Uuid,
    asset: String,
}
fn plain(path: &Path, dir: bool) -> Result<()> {
    let m = path.symlink_metadata()?;
    ensure!(!m.is_symlink() && if dir { m.is_dir() } else { m.is_file() });
    #[cfg(windows)]
    {
        use std::os::windows::fs::MetadataExt;
        ensure!(m.file_attributes() & 0x400 == 0);
    }
    Ok(())
}
fn read(path: &Path, max: usize) -> Result<Vec<u8>> {
    plain(path, false)?;
    let f = fs::File::open(path)?;
    ensure!(f.metadata()?.len() <= max as u64);
    let mut bytes = vec![];
    f.take(max as u64 + 1).read_to_end(&mut bytes)?;
    ensure!(bytes.len() <= max);
    Ok(bytes)
}
fn load(doc: Doc, asset: &Path) -> Result<Page> {
    doc.validate()?;
    let png = read(asset, IMG_LIMIT)?;
    ensure!(png.starts_with(b"\x89PNG\r\n\x1a\n"));
    let mut page = Page::decode(&png)?;
    ensure!(page.base.width() == doc.source_width && page.base.height() == doc.source_height);
    page.doc = doc;
    Ok(page)
}
pub fn open(path: &Path) -> Result<Page> {
    let root = if path.file_name().is_some_and(|n| n == "manifest.json") {
        path.parent().context("folder")?
    } else {
        path
    };
    if root.is_dir() {
        plain(root, true)?;
        plain(&root.join("assets"), true)?;
        let m: Manifest = serde_json::from_slice(&read(&root.join("manifest.json"), 65536)?)?;
        let d: Doc = serde_json::from_slice(&read(&root.join("document.json"), DOC_LIMIT)?)?;
        ensure!(
            m.asset == SOURCE
                && m.document_id == d.id
                && m.version == if d.image_clip.is_some() { 2 } else { 1 }
        );
        load(d, &root.join(SOURCE))
    } else {
        let mut page = Page::decode(&read(root, IMG_LIMIT)?)?;
        page.doc.name = root
            .file_stem()
            .unwrap_or_default()
            .to_string_lossy()
            .into_owned();
        Ok(page)
    }
}
pub fn save(page: &mut Page, path: &Path) -> Result<()> {
    page.doc.validate()?;
    ensure!(!path.try_exists()?, tr!("store.choose_name"));
    let stage = tempfile::Builder::new()
        .prefix(".lab-")
        .tempdir_in(path.parent().context("parent")?)?;
    let dir = stage.path();
    fs::create_dir(dir.join("assets"))?;
    fs::write(dir.join(SOURCE), page.source_png()?)?;
    fs::write(
        dir.join("manifest.json"),
        serde_json::to_vec(&Manifest {
            version: if page.doc.image_clip.is_some() { 2 } else { 1 },
            asset: SOURCE.into(),
            document_id: page.doc.id,
        })?,
    )?;
    fs::write(dir.join("document.json"), serde_json::to_vec(&page.doc)?)?;
    let check = open(dir)?;
    ensure!(check.doc == page.doc && check.png == page.png);
    fs::rename(dir, path)?;
    Ok(())
}
// Only the native save panel can authorize replacement. Drag files still use noclobber.
pub fn finish_export(page: &mut Page, data: &[u8], jpeg: bool) -> Result<String> {
    let options: crate::native::ImageExport = serde_json::from_slice(data)?;
    let path = options.path.context("missing destination")?;
    let [r, g, b] = options.background;
    let background = crate::model::Ink { r, g, b, a: 1. };
    ensure!(
        path.is_absolute()
            && options.jpeg == jpeg
            && background.valid()
            && (0.0..=1.0).contains(&options.quality)
    );
    let name = path
        .file_name()
        .context("filename")?
        .to_string_lossy()
        .into_owned();
    atomic(&path, &page.encode_with(jpeg, options.quality, background)?)?;
    Ok(name)
}
pub fn export(page: &mut Page, path: &Path, jpeg: bool) -> Result<()> {
    let mut f = NamedTempFile::new_in(path.parent().context("parent")?)?;
    f.write_all(&page.encode(jpeg)?)?;
    f.as_file().sync_all()?;
    f.persist_noclobber(path)?;
    Ok(())
}
pub(crate) fn atomic(path: &Path, bytes: &[u8]) -> Result<()> {
    let mut tmp = NamedTempFile::new_in(path.parent().context("parent")?)?;
    tmp.write_all(bytes)?;
    tmp.as_file().sync_all()?;
    tmp.persist(path)?;
    Ok(())
}
fn data_directory() -> Result<PathBuf> {
    if !crate::INSTALLED {
        return Ok(dirs::data_local_dir()
            .context("data directory")?
            .join("Capto Lab"));
    }
    #[cfg(windows)]
    {
        let exe = std::env::current_exe()?;
        let folder = exe.parent().context("executable folder")?;
        let portable = if folder
            .file_name()
            .is_some_and(|v| v.eq_ignore_ascii_case("current"))
            && folder.join("../Update.exe").is_file()
        {
            folder.parent().context("portable root")?
        } else {
            folder
        };
        let data = portable.join("Data");
        if data.exists() {
            plain(&data, true)?
        }
        Ok(data)
    }
    #[cfg(target_os = "macos")]
    {
        Ok(dirs::data_local_dir()
            .context("data directory")?
            .join("Capto"))
    }
}
pub fn root() -> Result<PathBuf> {
    let mut data = data_directory()?;
    if crate::INSTALLED {
        data.push("GPUI");
        if data.exists() {
            plain(&data, true)?
        }
    }
    Ok(data.join("Recovery"))
}

// Old .capto packages remain untouched. Only an explicit edit or checkpoint
// writes a new session. Current always wins over the previous generation.
pub fn legacy_entries(root: &Path) -> Vec<PathBuf> {
    let mut dirs = Vec::new();
    if plain(root, true).is_err() {
        return dirs;
    }
    if let Ok(list) = fs::read_dir(root) {
        for entry in list.flatten() {
            let path = entry.path();
            if path.extension().is_some_and(|v| v == "capto")
                && plain(&path, true).is_ok()
                && legacy_id(&path).is_some()
            {
                dirs.push(path)
            }
        }
    }
    dirs.sort_by_cached_key(|p| {
        (
            is_previous(p),
            std::cmp::Reverse(p.metadata().ok().and_then(|v| v.modified().ok())),
        )
    });
    dirs
}
fn is_previous(dir: &Path) -> bool {
    dir.file_stem()
        .is_some_and(|s| s.to_string_lossy().ends_with(".previous"))
}
fn legacy_id(dir: &Path) -> Option<Uuid> {
    let name = dir.file_stem()?.to_str()?;
    Uuid::parse_str(name.strip_suffix(".previous").unwrap_or(name)).ok()
}
pub fn work_list(root: &Path) -> Vec<PathBuf> {
    let mut dirs = recent(root);
    if crate::INSTALLED
        && let Ok(data) = data_directory()
    {
        dirs.extend(legacy_entries(&data.join("Recovery")));
        #[cfg(target_os = "macos")]
        if let Some(base) = dirs::data_local_dir() {
            dirs.extend(recent(&base.join("Capto Lab/Recovery")))
        }
    }
    dirs
}
pub fn resume(root: &Path, dir: &Path) -> Result<Page> {
    if dir.extension().is_some_and(|e| e == "capto") {
        return legacy_page(dir).or_else(|error| {
            if is_previous(dir) {
                return Err(error);
            }
            let id = legacy_id(dir).context("recovery ID")?;
            legacy_page(&dir.with_file_name(format!("{id}.previous.capto"))).map_err(|_| error)
        });
    }
    let mut page = restore(dir)?;
    if dir.parent() != Some(root) {
        page.session = Uuid::new_v4()
    }
    Ok(page)
}
fn legacy_page(dir: &Path) -> Result<Page> {
    let page = open(dir)?;
    ensure!(legacy_id(dir) == Some(page.doc.id), "recovery ID mismatch");
    Ok(page)
}
pub fn audit(root: &Path) -> Result<()> {
    plain(root, true)?;
    let paths = legacy_entries(root);
    ensure!(!paths.is_empty(), "no legacy packages");
    let mut good = 0;
    for (i, path) in paths.iter().enumerate() {
        let result = (|| -> Result<()> {
            let mut page = legacy_page(path)?;
            let restored: Doc = serde_json::from_slice(&serde_json::to_vec(&page.doc)?)?;
            ensure!(restored == page.doc);
            let raster = page.raster(None);
            ensure!(
                (raster.width(), raster.height())
                    == (page.doc.output_width, page.doc.output_height)
            );
            Ok(())
        })();
        match result {
            Ok(()) => good += 1,
            Err(e) => eprintln!("entry {}: {}", i + 1, e),
        }
    }
    println!(
        "Validated {good}/{} packages including {} previous generations",
        paths.len(),
        paths.iter().filter(|d| is_previous(d)).count()
    );
    ensure!(good == paths.len());
    Ok(())
}
pub fn checkpoint(root: &Path, page: &mut Page, draft: Option<&Doc>) -> Result<()> {
    let dir = root.join(page.session.to_string());
    fs::create_dir_all(&dir)?;
    plain(root, true)?;
    plain(&dir, true)?;
    let asset = dir.join("original.png");
    if !asset.try_exists()? {
        atomic(&asset, page.source_png()?)?
    } else {
        plain(&asset, false)?
    }
    let doc = draft.unwrap_or(&page.doc);
    doc.validate()?;
    let data = serde_json::to_vec(doc)?;
    ensure!(data.len() <= DOC_LIMIT);
    let current = dir.join("current.json");
    if let Ok(old) = read(&current, DOC_LIMIT)
        && let Ok(d) = serde_json::from_slice::<Doc>(&old)
        && d.validate().is_ok()
        && d.id == doc.id
        && old != data
    {
        atomic(&dir.join("previous.json"), &old)?;
    }
    atomic(&current, &data)
}
pub fn recent(root: &Path) -> Vec<PathBuf> {
    let mut entries = vec![];
    if plain(root, true).is_err() {
        return entries;
    }
    if let Ok(list) = fs::read_dir(root) {
        for item in list.flatten() {
            let dir = item.path();
            if Uuid::parse_str(&item.file_name().to_string_lossy()).is_ok()
                && plain(&dir, true).is_ok()
                && dir.join("original.png").is_file()
            {
                entries.push(dir)
            }
        }
    }
    entries.sort_by_cached_key(|d| {
        std::cmp::Reverse(
            ["current.json", "previous.json"]
                .iter()
                .filter_map(|s| d.join(s).metadata().ok()?.modified().ok())
                .max()
                .unwrap_or(SystemTime::UNIX_EPOCH),
        )
    });
    entries
}
pub fn restore(dir: &Path) -> Result<Page> {
    plain(dir, true)?;
    let id = Uuid::parse_str(dir.file_name().context("id")?.to_str().context("name")?)?;
    for name in ["current.json", "previous.json"] {
        if let Ok(data) = read(&dir.join(name), DOC_LIMIT)
            && let Ok(d) = serde_json::from_slice(&data)
            && let Ok(mut page) = load(d, &dir.join("original.png"))
        {
            page.session = id;
            return Ok(page);
        }
    }
    anyhow::bail!(tr!("store.no_checkpoint"))
}
pub fn description(dir: &Path) -> Option<(String, String)> {
    let old = dir.extension().is_some_and(|v| v == "capto");
    let filename = if old { "document.json" } else { "current.json" };
    let d: Doc = serde_json::from_slice(&read(&dir.join(filename), DOC_LIMIT).ok()?).ok()?;
    let prefix = if old {
        if is_previous(dir) {
            tr!("store.backup")
        } else {
            tr!("store.legacy")
        }
    } else if crate::INSTALLED && dir.parent() != root().ok().as_deref() {
        tr!("store.lab")
    } else {
        ""
    };
    Some((
        format!("{}{}", prefix, d.name),
        format!(
            tr!("store.details"),
            d.output_width,
            d.output_height,
            d.objects.len()
        ),
    ))
}
