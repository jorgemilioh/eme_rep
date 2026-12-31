//! Guarda los datos corregidos dentro de los archivos de música.
//!
//! El archivo nuevo se prepara aparte y se comprueba entero antes de tocar el del usuario. Se
//! guarda lo justo para dejarlo después, byte a byte, como estaba.

use std::{
    fs::{self, File, OpenOptions},
    io,
    path::{Path, PathBuf},
    thread,
    time::Duration,
};

use lofty::{
    config::WriteOptions,
    file::{AudioFile, TaggedFile, TaggedFileExt},
    id3::v2::{Id3v2Tag, Id3v2Version},
    picture::{MimeType, Picture, PictureType},
    tag::{ItemKey, Tag, TagType},
};

use crate::{
    artwork::{self, Artwork},
    db::Fix,
    patch::Patch,
    scanner,
    tags::{self, Reading, Tags},
};

/// Se lee entero en memoria.
const MAX_BYTES: u64 = 512 * 1024 * 1024;
/// Lo que ocupan las etiquetas sin contar la carátula. Más, es que se ha movido algo más.
const MAX_PATCH: u64 = 8 * 1024 * 1024;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Outcome {
    Done,
    /// No había nada que guardar ni que deshacer.
    Nothing,
    /// El formato no admite etiquetas, o no se conoce.
    Format,
    /// De solo lectura, en uso, sin permiso o sin espacio.
    Locked,
    /// Otro programa lo ha cambiado: ya no se puede volver al de antes.
    Changed,
    /// Lo preparado no salió como debía; el archivo no se ha tocado.
    Broken,
}

impl From<io::Error> for Outcome {
    fn from(_: io::Error) -> Self {
        Self::Locked
    }
}

/// Para volver al archivo de antes.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Undo {
    /// Huella del de antes.
    pub was: [u8; 32],
    /// Huella del que dejó la app.
    pub now: [u8; 32],
    pub patch: Vec<u8>,
}

/// Lo que la base de datos sabe de una canción por guardar.
#[derive(Debug, Clone)]
pub struct Job {
    pub id: i64,
    pub path: String,
    pub fix: Option<Fix>,
    pub undo: Option<Undo>,
}

/// Un archivo nuevo, preparado y comprobado, que falta poner en su sitio.
pub struct Staged {
    pub id: i64,
    /// La clave en la base de datos.
    pub path: String,
    pub tags: Tags,
    pub undo: Option<Undo>,
    song: PathBuf,
    fresh: Temp,
    kept: Option<PathBuf>,
}

/// Se borra solo.
struct Temp(PathBuf);

impl Drop for Temp {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.0);
    }
}

/// Prepara el archivo con lo corregido o, con `restore`, el de antes.
///
/// `room` es para cuando el sistema solo deja escribir encima, como Android: ahí se prepara, y
/// ahí queda una copia del original hasta que todo termina, por si se corta a la mitad. Sin él,
/// se prepara junto a la canción y se cambia uno por otro de golpe.
pub fn stage(
    job: Job,
    restore: bool,
    covers: &Path,
    room: Option<&Path>,
) -> Result<Staged, Outcome> {
    let song = match room {
        Some(_) => PathBuf::from(&job.path),
        // Para no cambiar un enlace por un archivo.
        None => fs::canonicalize(&job.path)?,
    };
    let about = fs::metadata(&song)?;
    if !about.is_file() || (room.is_none() && about.permissions().readonly()) {
        return Err(Outcome::Locked);
    }
    if about.len() > MAX_BYTES {
        return Err(Outcome::Format);
    }
    let kept = room.map(|r| r.join(format!("{}.{KEPT}", job.id)));
    // Si está, la vez anterior se cortó a la mitad: el original es ese, no el de la canción.
    let cut = kept.as_ref().is_some_and(|k| k.exists());
    if let (Some(room), Some(kept), false) = (room, &kept, cut) {
        fs::create_dir_all(room)?;
        let half = Temp(room.join(format!("{}.copia", job.id)));
        fs::copy(&song, &half.0)?;
        fs::rename(&half.0, kept)?;
    }
    let source = kept.as_deref().unwrap_or(&song);
    match build(&job, restore, cut, covers, &song, source, room) {
        Ok((fresh, tags, undo)) => Ok(Staged {
            id: job.id,
            path: job.path,
            tags,
            undo,
            song,
            fresh,
            kept,
        }),
        Err(e) => {
            if let (Some(kept), false) = (&kept, cut) {
                let _ = fs::remove_file(kept);
            }
            Err(e)
        }
    }
}

const KEPT: &str = "antes";

fn temp(room: Option<&Path>, id: i64, song: &Path, what: &str) -> Temp {
    let name = song.file_name().unwrap_or_default().to_string_lossy();
    Temp(match room {
        Some(room) => room.join(format!("{id}.{what}")),
        // Con esa extensión, un escaneo no lo toma por una canción.
        None => song.with_file_name(format!("{name}.reproductor-{what}")),
    })
}

fn build(
    job: &Job,
    restore: bool,
    cut: bool,
    covers: &Path,
    song: &Path,
    source: &Path,
    room: Option<&Path>,
) -> Result<(Temp, Tags, Option<Undo>), Outcome> {
    let temp = |what| temp(room, job.id, song, what);
    let current = hash(source)?;
    // El de antes de la primera corrección, no el de antes de esta.
    let mut first = None;
    let mut was = current;
    match &job.undo {
        Some(undo) if undo.now == current => {
            let base = temp("base");
            let patch = Patch::from_bytes(&undo.patch).ok_or(Outcome::Broken)?;
            patch.apply(&File::open(source)?, &mut File::create(&base.0)?)?;
            if hash(&base.0)? != undo.was {
                return Err(Outcome::Broken);
            }
            was = undo.was;
            first = Some(base);
        }
        Some(_) if restore => return Err(Outcome::Changed),
        _ => {}
    }
    let base = first.as_ref().map_or(source, |t| t.0.as_path());

    let fresh = temp("nuevo");
    let mut undo = None;
    if restore {
        if job.undo.is_none() && !cut {
            return Err(Outcome::Nothing);
        }
        fs::copy(base, &fresh.0)?;
        File::options().write(true).open(&fresh.0)?.sync_all()?;
    } else {
        let mut fix = job.fix.clone().ok_or(Outcome::Nothing)?;
        fs::copy(source, &fresh.0)?;
        let before = tags::read_as(source, song);
        let picture = write(&fresh.0, song, &mut fix, &before, covers)?;
        let after = tags::read_as(&fresh.0, song);
        if !as_expected(&before, &after, &fix, picture.as_deref()) {
            return Err(Outcome::Broken);
        }
        let new = File::open(&fresh.0)?;
        let most = MAX_PATCH
            + before.picture.map_or(0, |p| p.len() as u64)
            + job.undo.as_ref().map_or(0, |u| u.patch.len() as u64);
        let patch = Patch::make(&File::open(base)?, &new, most)?.ok_or(Outcome::Broken)?;
        let mut back = blake3::Hasher::new();
        patch.apply(&new, &mut back)?;
        if *back.finalize().as_bytes() != was {
            return Err(Outcome::Broken);
        }
        undo = Some(Undo {
            was,
            now: hash(&fresh.0)?,
            patch: patch.to_bytes(),
        });
    }
    let reading = tags::read_as(&fresh.0, song);
    let tags = scanner::with_cover(reading, song, &Artwork::new(covers)?).0;
    Ok((fresh, tags, undo))
}

impl Staged {
    pub fn song(&self) -> &Path {
        &self.song
    }

    pub fn fresh(&self) -> &Path {
        &self.fresh.0
    }

    /// La copia del original, o el propio original si no hace falta.
    pub fn kept(&self) -> &Path {
        self.kept.as_deref().unwrap_or(&self.song)
    }

    /// Cambia el archivo del usuario por el nuevo, de golpe: nunca queda a medias.
    pub fn place(&self) -> io::Result<()> {
        #[cfg(windows)]
        {
            // Para el usuario sigue siendo el mismo archivo.
            use std::os::windows::fs::FileTimesExt;
            if let Ok(created) = fs::metadata(&self.song).and_then(|m| m.created()) {
                let times = fs::FileTimes::new().set_created(created);
                let _ = File::options()
                    .write(true)
                    .open(&self.fresh.0)
                    .and_then(|f| f.set_times(times));
            }
        }
        let mut tries = 0;
        loop {
            match fs::rename(&self.fresh.0, &self.song) {
                // Un antivirus puede estar mirando el recién escrito.
                Err(_) if tries < 5 => {
                    tries += 1;
                    thread::sleep(Duration::from_millis(80));
                }
                done => return done,
            }
        }
    }

    /// Ya está en su sitio y apuntado en la base de datos.
    pub fn finish(self) {
        if let Some(kept) = &self.kept {
            let _ = fs::remove_file(kept);
        }
    }

    /// No se pudo poner. La copia se queda si la canción ha llegado a cambiar.
    pub fn give_up(self) {
        if let Some(kept) = &self.kept
            && let (Ok(a), Ok(b)) = (hash(kept), hash(&self.song))
            && a == b
        {
            let _ = fs::remove_file(kept);
        }
    }
}

/// Las canciones que se quedaron a medias. Borra lo que sobra de las que no.
pub fn cut_short(room: &Path, job: impl Fn(i64) -> Option<Job>) -> io::Result<Vec<i64>> {
    let mut out = Vec::new();
    let Ok(files) = fs::read_dir(room) else {
        return Ok(out);
    };
    for file in files {
        let path = file?.path();
        let id = path
            .file_stem()
            .and_then(|s| s.to_str()?.parse().ok())
            .filter(|_| path.extension().is_some_and(|e| e == KEPT));
        let halfway = id.and_then(&job).is_some_and(|job| {
            let Ok(now) = hash(Path::new(&job.path)) else {
                return false;
            };
            hash(&path).is_ok_and(|was| was != now) && job.undo.is_none_or(|u| u.now != now)
        });
        match id {
            Some(id) if halfway => out.push(id),
            _ => fs::remove_file(path)?,
        }
    }
    Ok(out)
}

fn hash(path: &Path) -> io::Result<[u8; 32]> {
    let mut hasher = blake3::Hasher::new();
    hasher.update_reader(File::open(path)?)?;
    Ok(*hasher.finalize().as_bytes())
}

/// Pone lo corregido en `file`, sin tocar lo demás. Devuelve la carátula puesta.
fn write(
    file: &Path,
    name: &Path,
    fix: &mut Fix,
    before: &Reading,
    covers: &Path,
) -> Result<Option<Vec<u8>>, Outcome> {
    let mut song = tags::parse(file, name).ok_or(Outcome::Format)?;
    let main = song.primary_tag_type();
    if !song.tag_support(main).is_writable() {
        return Err(Outcome::Format);
    }
    let named = song.tags().iter().any(|t| {
        t.get_string(ItemKey::TrackTitle)
            .is_some_and(|s| !s.trim().is_empty())
    });
    if !named {
        // Los que salían del nombre del archivo dejarían de verse.
        fix.title.get_or_insert_with(|| before.tags.title.clone());
        fix.artist.get_or_insert_with(|| before.tags.artist.clone());
    }
    // Muchos equipos no entienden la 2.4: se queda en la que tenga, y en la 2.3 si no tenía.
    let version = song
        .tag(TagType::Id3v2)
        .map(|t| Id3v2Tag::from(t.clone()).original_version());
    let mut options = WriteOptions::new();
    options.use_id3v23(version != Some(Id3v2Version::V4));
    if song.primary_tag().is_none() {
        let tag = first_tag(main, &song);
        song.insert_tag(tag);
    }
    let cover = match &fix.cover {
        Some(c) => Some(fs::read(artwork::file(covers, &c.name, artwork::LARGE))?),
        None => None,
    };
    let picture = cover.as_ref().map(|bytes| {
        Picture::unchecked(bytes.clone())
            .pic_type(PictureType::CoverFront)
            .mime_type(MimeType::Jpeg)
            .build()
    });
    let kinds: Vec<TagType> = song.tags().iter().map(Tag::tag_type).collect();
    for kind in kinds {
        if let Some(tag) = song.tag_mut(kind) {
            set(tag, fix, picture.as_ref(), kind == main);
        }
    }
    let mut target = OpenOptions::new().read(true).write(true).open(file)?;
    song.save_to(&mut target, options)
        .map_err(|_| Outcome::Format)?;
    target.sync_all()?;
    Ok(cover)
}

/// Una etiqueta del tipo que mira todo el mundo, con lo que digan las otras del archivo.
fn first_tag(kind: TagType, song: &TaggedFile) -> Tag {
    let mut tag = Tag::new(kind);
    for old in song.tags() {
        for item in old.items() {
            if tag.get(item.key()).is_none() {
                tag.push(item.clone());
            }
        }
        if tag.pictures().is_empty() {
            for picture in old.pictures() {
                tag.push_picture(picture.clone());
            }
        }
    }
    tag
}

fn set(tag: &mut Tag, fix: &Fix, picture: Option<&Picture>, main: bool) {
    // Se escribe en la primera clave que exista en este formato, y las demás dirían otra cosa.
    let mut put = |keys: &[ItemKey], value: &str| {
        let mut done = value.is_empty();
        for key in keys {
            if done || !tag.insert_text(*key, value.to_owned()) {
                tag.remove_key(*key);
            } else {
                done = true;
            }
        }
    };
    let texts: [(&[ItemKey], &Option<String>); 5] = [
        (&[ItemKey::TrackTitle], &fix.title),
        (&[ItemKey::TrackArtist, ItemKey::TrackArtists], &fix.artist),
        (&[ItemKey::AlbumTitle], &fix.album),
        (
            &[ItemKey::AlbumArtist, ItemKey::AlbumArtists],
            &fix.album_artist,
        ),
        (&[ItemKey::Genre], &fix.genre),
    ];
    for (keys, value) in texts {
        if let Some(value) = value {
            put(keys, value);
        }
    }
    let numbers: [(&[ItemKey], Option<u32>); 3] = [
        (&[ItemKey::RecordingDate, ItemKey::Year], fix.year),
        (&[ItemKey::TrackNumber], fix.track_no),
        (&[ItemKey::DiscNumber], fix.disc_no),
    ];
    for (keys, value) in numbers {
        match value {
            Some(0) => put(keys, ""),
            Some(n) => put(keys, &n.to_string()),
            None => {}
        }
    }
    let Some(picture) = picture else { return };
    let front = |p: &Picture| p.pic_type() == PictureType::CoverFront;
    let pictures = tag.pictures();
    // Un M4A no distingue entre unas y otras: la primera es la carátula.
    let at = pictures.iter().position(front).or_else(|| {
        pictures
            .iter()
            .position(|p| p.pic_type() == PictureType::Other)
    });
    match at {
        Some(i) => tag.set_picture(i, picture.clone()),
        None if main => tag.push_picture(picture.clone()),
        None => {}
    }
}

/// Lo corregido ha cambiado, y nada más.
fn as_expected(before: &Reading, after: &Reading, fix: &Fix, picture: Option<&[u8]>) -> bool {
    let (old, now) = (&before.tags, &after.tags);
    let text =
        |new: &Option<String>, old: &String, now: &String| new.as_ref().unwrap_or(old) == now;
    let number = |new: Option<u32>, old: Option<u32>, now| new.or(old).filter(|n| *n > 0) == now;
    after.readable
        && text(&fix.title, &old.title, &now.title)
        && text(&fix.artist, &old.artist, &now.artist)
        && text(&fix.album, &old.album, &now.album)
        && text(&fix.album_artist, &old.album_artist, &now.album_artist)
        && text(&fix.genre, &old.genre, &now.genre)
        && number(fix.year, old.year, now.year)
        && number(fix.track_no, old.track_no, now.track_no)
        && number(fix.disc_no, old.disc_no, now.disc_no)
        && old.lyrics == now.lyrics
        && old.duration_ms.abs_diff(now.duration_ms) <= 100
        && picture.or(before.picture.as_deref()) == after.picture.as_deref()
}
