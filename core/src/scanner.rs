//! Escaneo: solo abre los archivos nuevos o cambiados.

use std::{
    collections::{HashMap, HashSet},
    fs,
    io::{self, Read},
    path::{Path, PathBuf},
    time::{SystemTime, UNIX_EPOCH},
};

use rayon::prelude::*;
use rusqlite::params;
use walkdir::WalkDir;

use crate::{
    artwork::Artwork,
    db::{self, Db, Stamp},
    error::Result,
    lyrics::{self, Lyrics},
    tags::{self, Reading, Tags},
};

const AUDIO: [&str; 16] = [
    "mp3", "flac", "m4a", "m4b", "aac", "ogg", "oga", "opus", "wav", "aif", "aiff", "wv", "ape",
    "mpc", "dsf", "wma",
];
const IMAGES: [&str; 4] = ["jpg", "jpeg", "png", "webp"];
/// En orden de preferencia.
const FOLDER_COVERS: [&str; 5] = ["cover", "folder", "front", "album", "portada"];
/// Archivos por transacción: lo ya leído queda guardado si se cierra la app.
const BATCH: usize = 200;

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct Progress {
    pub done: u32,
    pub total: u32,
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct Summary {
    pub added: u32,
    pub updated: u32,
    pub moved: u32,
    pub missing: u32,
    /// Dañados o sin formato reconocible; entran solo con su nombre.
    pub unreadable: u32,
    pub cancelled: bool,
}

/// De dónde sale la música.
#[derive(Debug, Clone)]
pub enum Source {
    /// Carpetas con todo lo que tengan dentro.
    Folders(Vec<PathBuf>),
    /// La lista que da el sistema, como MediaStore en Android.
    Files(Vec<PathBuf>),
}

struct Found {
    path: PathBuf,
    key: String,
    stamp: Stamp,
}

#[derive(Default)]
struct Walk {
    audio: Vec<Found>,
    /// Imagen que sirve de carátula a cada carpeta, con su preferencia.
    covers: HashMap<PathBuf, (usize, PathBuf)>,
    /// Carpetas que no se pudieron leer enteras: de lo que falte en ellas no se sabe nada.
    unread: Vec<PathBuf>,
}

/// Deja la biblioteca igual que `source`: lo que no esté ahí se oculta, sin perder sus datos.
/// `progress` devuelve `false` para parar.
pub fn scan(
    db: &mut Db,
    source: &Source,
    covers: &Path,
    progress: impl FnMut(Progress) -> bool,
) -> Result<Summary> {
    let summary = update(db, source, covers, progress)?;
    // Por si se ha ocultado una carpeta mientras se leía.
    db.keep_hidden()?;
    Ok(summary)
}

fn update(
    db: &mut Db,
    source: &Source,
    covers: &Path,
    mut progress: impl FnMut(Progress) -> bool,
) -> Result<Summary> {
    let mut summary = Summary::default();
    let artwork = Artwork::new(covers)?;
    let mut walk = match source {
        Source::Folders(roots) => walk(roots),
        Source::Files(files) => listed(files),
    };
    let hidden = db.hidden()?;
    walk.audio.retain(|f| !db::inside(&hidden, &f.path));
    let known = db.known()?;
    let present: HashSet<&str> = walk.audio.iter().map(|f| f.key.as_str()).collect();

    // Una carpeta que no se pudo leer (un USB desconectado) no oculta sus canciones; una que el
    // usuario quitó, sí.
    let gone: Vec<_> = known
        .iter()
        .filter(|(path, _)| !present.contains(path.as_str()))
        .map(|(path, k)| {
            let lost = !walk
                .unread
                .iter()
                .any(|root| Path::new(path).starts_with(root));
            (path, *k, lost)
        })
        .filter(|(_, k, lost)| *lost || k.missing)
        .collect();

    // Mismo tamaño y fecha en otra ruta: el archivo se movió. Con dudas, no se adivina.
    let mut movable: HashMap<(i64, i64), Vec<(&String, i64)>> = HashMap::new();
    for (path, k, _) in &gone {
        movable
            .entry((k.stamp.size, k.stamp.modified_ms))
            .or_default()
            .push((path, k.id));
    }

    let mut pending = Vec::new();
    let mut moved_ids = HashSet::new();
    let tx = db.conn.transaction()?;
    for file in &walk.audio {
        match known.get(&file.key) {
            Some(k) if k.stamp == file.stamp => {
                if k.missing {
                    tx.execute("UPDATE track SET missing = 0 WHERE id = ?1", [k.id])?;
                }
            }
            Some(_) => pending.push((file, false)),
            None => {
                let twins = movable.get(&(file.stamp.size, file.stamp.modified_ms));
                match twins.map(Vec::as_slice) {
                    Some(&[(_, id)]) if moved_ids.insert(id) => {
                        tx.execute(
                            "UPDATE track SET path = ?2, missing = 0 WHERE id = ?1",
                            params![id, file.key],
                        )?;
                        summary.moved += 1;
                    }
                    _ => pending.push((file, true)),
                }
            }
        }
    }
    for (_, k, lost) in &gone {
        if *lost && !k.missing && !moved_ids.contains(&k.id) {
            tx.execute("UPDATE track SET missing = 1 WHERE id = ?1", [k.id])?;
            summary.missing += 1;
        }
    }
    tx.commit()?;

    // Las que no aparecen, por si alguna de las nuevas es la misma con otra fecha.
    let mut lost: HashMap<i64, Vec<(i64, bool)>> = HashMap::new();
    for (_, k, lost_now) in &gone {
        if !moved_ids.contains(&k.id) {
            lost.entry(k.stamp.size)
                .or_default()
                .push((k.id, *lost_now && !k.missing));
        }
    }

    let total = pending.len() as u32;
    let mut done = 0;
    if !progress(Progress { done, total }) {
        summary.cancelled = true;
        return Ok(summary);
    }
    for batch in pending.chunks(BATCH) {
        let read: Vec<(Tags, bool)> = batch
            .par_iter()
            .map(|(file, _)| read_with_cover(&file.path, &walk.covers, &artwork))
            .collect();
        let now = now_ms();
        let tx = db.conn.transaction()?;
        for ((file, is_new), (tags, readable)) in batch.iter().zip(&read) {
            let mut same = None;
            if *is_new && let Some(all) = lost.get_mut(&file.stamp.size) {
                let ids: Vec<i64> = all.iter().map(|(id, _)| *id).collect();
                if let Some(id) = same_song(&tx, &ids, file, tags)? {
                    let at = all.iter().position(|(other, _)| *other == id);
                    same = at.map(|at| all.swap_remove(at));
                }
            }
            if let Some((id, counted)) = same {
                tx.execute(
                    "UPDATE track SET path = ?2 WHERE id = ?1",
                    params![id, file.key],
                )?;
                summary.missing -= u32::from(counted);
            }
            db::upsert(&tx, &file.key, file.stamp, tags, now)?;
            if !is_new || same.is_some() {
                db::refix(&tx, &file.key)?;
            }
            *(if same.is_some() {
                &mut summary.moved
            } else if *is_new {
                &mut summary.added
            } else {
                &mut summary.updated
            }) += 1;
            summary.unreadable += u32::from(!readable);
        }
        tx.commit()?;
        done += batch.len() as u32;
        if !progress(Progress { done, total }) && done < total {
            summary.cancelled = true;
            return Ok(summary);
        }
    }
    Ok(summary)
}

/// Cuál de `ids`, del mismo tamaño que `file`, es la misma canción: algunos programas cambian la
/// fecha al mover. Con dudas, ninguna.
fn same_song(
    conn: &rusqlite::Connection,
    ids: &[i64],
    file: &Found,
    tags: &Tags,
) -> Result<Option<i64>> {
    // El título que se compara es el del archivo, no el corregido.
    let mut stmt = conn.prepare_cached(
        "SELECT t.path, t.duration_ms, coalesce(f.title, t.title)
         FROM track t LEFT JOIN fix f ON f.track_id = t.id AND f.kind = 0 WHERE t.id = ?1",
    )?;
    let mut found = None;
    for id in ids {
        let (path, ms, title): (String, i64, String) =
            stmt.query_row([id], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))?;
        let named = Path::new(&path).file_name() == file.path.file_name() || title == tags.title;
        if ms != i64::from(tags.duration_ms) || !named {
            continue;
        }
        if found.is_some() {
            return Ok(None);
        }
        found = Some(*id);
    }
    Ok(found)
}

/// La letra de una canción: el `.lrc` de al lado, la del archivo o la traída de Internet, por
/// ese orden, pero mejor la que tenga tiempos.
///
/// `given` es el archivo de al lado cuando no se puede leer por su ruta, como en Android.
pub fn lyrics_for(db: &Db, id: i64, path: &Path, given: Option<Vec<u8>>) -> Result<Option<Lyrics>> {
    Ok(lyrics_and_text(db, id, path, given)?.map(|(lyrics, _)| lyrics))
}

/// La que se enseña, y su texto tal como está escrito.
pub fn lyrics_and_text(
    db: &Db,
    id: i64,
    path: &Path,
    given: Option<Vec<u8>>,
) -> Result<Option<(Lyrics, String)>> {
    let read = |text: Option<String>| {
        text.map(|t| (lyrics::parse(&t), t))
            .filter(|(l, _)| !l.lines.is_empty())
    };
    // La que se escribe aquí es a propósito: manda sobre todas.
    if let Some((l, text)) = read(db.own_lyrics(id)?) {
        return Ok(Some((Lyrics { own: true, ..l }, text)));
    }
    let beside = read(
        given
            .or_else(|| {
                ["lrc", "txt"]
                    .iter()
                    .find_map(|ext| read_text(&path.with_extension(ext)))
            })
            .map(|bytes| lyrics::decode(&bytes)),
    );
    if beside.as_ref().is_some_and(|(l, _)| l.synced) {
        return Ok(beside);
    }
    let embedded = read(db.embedded_lyrics(id)?);
    let online = read(db.online_lyrics(id)?).map(|(l, t)| (Lyrics { online: true, ..l }, t));
    let mut all: Vec<_> = [beside, embedded, online].into_iter().flatten().collect();
    let best = all.iter().position(|(l, _)| l.synced).unwrap_or(0);
    Ok((!all.is_empty()).then(|| all.swap_remove(best)))
}

/// `None` si no está o si es demasiado grande para ser una letra.
fn read_text(path: &Path) -> Option<Vec<u8>> {
    // El doble: en UTF-16 cada letra ocupa dos.
    let most = 2 * lyrics::MAX_BYTES;
    let mut bytes = Vec::new();
    let file = fs::File::open(path).ok()?;
    file.take(most as u64 + 1).read_to_end(&mut bytes).ok()?;
    (bytes.len() <= most).then_some(bytes)
}

fn read_with_cover(
    path: &Path,
    covers: &HashMap<PathBuf, (usize, PathBuf)>,
    artwork: &Artwork,
) -> (Tags, bool) {
    let beside = || Some(covers.get(path.parent()?)?.1.clone());
    finish(tags::read(path), beside, artwork)
}

/// Como al escanear, pero de una sola canción ya leída.
pub(crate) fn with_cover(reading: Reading, song: &Path, artwork: &Artwork) -> (Tags, bool) {
    let beside = || {
        let mut covers = HashMap::new();
        for file in fs::read_dir(song.parent()?).ok()?.flatten() {
            let path = file.path();
            let ext = path
                .extension()
                .map(|e| e.to_string_lossy().to_ascii_lowercase());
            if ext.is_some_and(|e| IMAGES.contains(&e.as_str())) {
                note_cover(&mut covers, &path);
            }
        }
        Some(covers.into_values().next()?.1)
    };
    finish(reading, beside, artwork)
}

fn finish(
    reading: Reading,
    beside: impl FnOnce() -> Option<PathBuf>,
    artwork: &Artwork,
) -> (Tags, bool) {
    let mut tags = reading.tags;
    tags.cover = reading
        .picture
        .and_then(|bytes| artwork.store(&bytes))
        .or_else(|| artwork.store_file(&beside()?));
    (tags, reading.readable)
}

impl Found {
    fn new(path: &Path, size: u64, modified: io::Result<SystemTime>) -> Option<Self> {
        Some(Self {
            path: path.to_owned(),
            key: path.to_str()?.to_owned(),
            stamp: Stamp {
                size: size as i64,
                modified_ms: modified.map(to_ms).unwrap_or(0),
            },
        })
    }
}

fn listed(files: &[PathBuf]) -> Walk {
    let mut out = Walk::default();
    for path in files.iter().collect::<HashSet<_>>() {
        match fs::metadata(path) {
            Ok(m) => out.audio.extend(Found::new(path, m.len(), m.modified())),
            // El sistema aún no sabe que se borró.
            Err(e) if e.kind() == io::ErrorKind::NotFound => {}
            Err(_) => out.unread.push(path.clone()),
        }
    }
    // Una lista vacía suele ser un permiso retirado, no una biblioteca borrada.
    if files.is_empty() {
        out.unread.push(PathBuf::new());
    }
    out
}

fn walk(roots: &[PathBuf]) -> Walk {
    let mut out = Walk::default();
    let mut seen = HashSet::new();
    for root in roots {
        // En Windows, `C:/Música` y `C:\Música` son la misma carpeta y deben dar la misma clave.
        let root = std::path::absolute(root).unwrap_or_else(|_| root.clone());
        let mut complete = true;
        let entries = WalkDir::new(&root)
            .into_iter()
            .filter_entry(|e| e.depth() == 0 || !e.file_name().to_string_lossy().starts_with('.'));
        for entry in entries {
            let Ok(entry) = entry else {
                complete = false;
                continue;
            };
            if !entry.file_type().is_file() {
                continue;
            }
            let path = entry.path();
            let Some(ext) = path
                .extension()
                .map(|e| e.to_string_lossy().to_ascii_lowercase())
            else {
                continue;
            };
            if IMAGES.contains(&ext.as_str()) {
                note_cover(&mut out.covers, path);
            } else if AUDIO.contains(&ext.as_str()) {
                let Some(found) = entry
                    .metadata()
                    .ok()
                    .and_then(|m| Found::new(path, m.len(), m.modified()))
                else {
                    complete = false;
                    continue;
                };
                // Dos carpetas elegidas pueden estar una dentro de otra.
                if seen.insert(found.key.clone()) {
                    out.audio.push(found);
                }
            }
        }
        if !complete {
            out.unread.push(root);
        }
    }
    out
}

fn note_cover(covers: &mut HashMap<PathBuf, (usize, PathBuf)>, path: &Path) {
    let (Some(dir), Some(stem)) = (path.parent(), path.file_stem()) else {
        return;
    };
    let stem = stem.to_string_lossy().to_lowercase();
    let Some(rank) = FOLDER_COVERS.iter().position(|name| *name == stem) else {
        return;
    };
    let better = covers.get(dir).is_none_or(|(current, _)| rank < *current);
    if better {
        covers.insert(dir.to_owned(), (rank, path.to_owned()));
    }
}

fn to_ms(time: SystemTime) -> i64 {
    time.duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

/// Para saber después si ha cambiado.
pub(crate) fn stamp(path: &Path) -> io::Result<Stamp> {
    let about = fs::metadata(path)?;
    Ok(Stamp {
        size: about.len() as i64,
        modified_ms: about.modified().map(to_ms).unwrap_or(0),
    })
}

pub(crate) fn now_ms() -> i64 {
    to_ms(SystemTime::now())
}
