//! Lo único que Dart ve del núcleo. Pocas llamadas y en bloque: nunca una por fila ni por fotograma.

use std::{
    collections::HashMap,
    path::{Path, PathBuf},
    sync::{
        atomic::{AtomicBool, Ordering},
        Mutex, MutexGuard,
    },
};

use anyhow::Result;
use flutter_rust_bridge::frb;
use reproductor_core::{
    artwork::{Artwork, Cover},
    db::{self, Db, Fix as CoreFix},
    discard, lyrics as reading,
    saver::{self, Staged},
    scanner::{self, Source},
    sound,
};

pub use reproductor_core::{
    db::{Album, Artist, By, Choice, Face, Folder, Playlist, Session, Sort, Track},
    lyrics::{Line, Lyrics, Word},
    saver::Outcome,
    scanner::Summary,
};

use crate::frb_generated::StreamSink;

/// La biblioteca abierta. Es la única dueña de la base de datos.
#[frb(opaque)]
pub struct Library {
    db: Mutex<Db>,
    file: PathBuf,
    covers: PathBuf,
    /// Donde Android prepara los archivos antes de cambiarlos.
    room: PathBuf,
    /// Los preparados que faltan por poner.
    staged: Mutex<HashMap<i64, Staged>>,
    /// Un solo escaneo a la vez.
    scanning: Mutex<()>,
    stop: AtomicBool,
}

/// Datos nuevos de una canción. Lo que no venga se queda como está; vacío o cero, se quita.
pub struct Fix {
    pub id: i64,
    pub title: Option<String>,
    pub artist: Option<String>,
    pub album: Option<String>,
    pub album_artist: Option<String>,
    pub genre: Option<String>,
    pub year: Option<u32>,
    pub track_no: Option<u32>,
    pub disc_no: Option<u32>,
    /// De `store_cover`, con su color.
    pub cover: Option<String>,
    pub color: Option<u32>,
}

impl From<Fix> for CoreFix {
    fn from(f: Fix) -> Self {
        Self {
            id: f.id,
            title: f.title,
            artist: f.artist,
            album: f.album,
            album_artist: f.album_artist,
            genre: f.genre,
            year: f.year,
            track_no: f.track_no,
            disc_no: f.disc_no,
            cover: f
                .cover
                .zip(f.color)
                .map(|(name, color)| Cover { name, color }),
        }
    }
}

/// Un archivo listo para poner en su sitio, si `outcome` es `Done`.
pub struct Ready {
    pub outcome: Outcome,
    pub song: String,
    pub fresh: String,
    /// La copia del original, por si falla al ponerlo.
    pub kept: String,
}

pub struct ScanEvent {
    pub done: u32,
    pub total: u32,
    /// Solo en el último aviso.
    pub summary: Option<Summary>,
}

impl Library {
    /// `data_dir` guarda la base de datos y las carátulas.
    pub fn open(data_dir: String) -> Result<Library> {
        let dir = Path::new(&data_dir);
        std::fs::create_dir_all(dir)?;
        let file = dir.join("biblioteca.db");
        Ok(Library {
            db: Mutex::new(Db::open(&file)?),
            file,
            covers: dir.join("caratulas"),
            room: dir.join("guardando"),
            staged: Mutex::default(),
            scanning: Mutex::new(()),
            stop: AtomicBool::new(false),
        })
    }

    pub fn count(&self, filter: Filter) -> Result<u32> {
        Ok(self.db().count(&filter.into())?)
    }

    pub fn tracks(
        &self,
        filter: Filter,
        sort: Sort,
        offset: u32,
        limit: u32,
    ) -> Result<Vec<Track>> {
        Ok(self.db().tracks(&filter.into(), sort, offset, limit)?)
    }

    pub fn albums(&self) -> Result<Vec<Album>> {
        Ok(self.db().albums()?)
    }

    pub fn artists(&self) -> Result<Vec<Artist>> {
        Ok(self.db().artists()?)
    }

    pub fn folders(&self) -> Result<Vec<Folder>> {
        Ok(self.db().folders()?)
    }

    /// Carpetas elegidas por el usuario.
    pub fn roots(&self) -> Result<Vec<String>> {
        Ok(self.db().roots()?)
    }

    pub fn add_root(&self, path: String) -> Result<()> {
        Ok(self.db().add_root(&path)?)
    }

    pub fn remove_root(&self, path: String) -> Result<()> {
        Ok(self.db().remove_root(&path)?)
    }

    /// Carpetas ocultas por el usuario.
    pub fn hidden(&self) -> Result<Vec<String>> {
        Ok(self.db().hidden()?)
    }

    /// Oculta una carpeta y lo que tenga dentro. Devuelve las canciones que dejan de verse.
    pub fn hide_folder(&self, path: String) -> Result<Vec<i64>> {
        Ok(self.db().hide_folder(&path)?)
    }

    /// Sus canciones vuelven con el siguiente escaneo.
    pub fn show_folder(&self, path: String) -> Result<()> {
        Ok(self.db().show_folder(&path)?)
    }

    pub fn search(&self, text: String, limit: u32) -> Result<Vec<Track>> {
        Ok(self.db().search(&text, limit)?)
    }

    pub fn set_liked(&self, id: i64, liked: bool) -> Result<()> {
        Ok(self.db().set_liked(id, liked)?)
    }

    /// Las que existan, en el orden pedido.
    pub fn tracks_by_id(&self, ids: Vec<i64>) -> Result<Vec<Track>> {
        Ok(self.db().tracks_by_id(&ids)?)
    }

    pub fn playlists(&self) -> Result<Vec<Playlist>> {
        Ok(self.db().playlists()?)
    }

    pub fn create_playlist(&self, name: String) -> Result<i64> {
        Ok(self.db().create_playlist(&name)?)
    }

    pub fn rename_playlist(&self, id: i64, name: String) -> Result<()> {
        Ok(self.db().rename_playlist(id, &name)?)
    }

    pub fn delete_playlist(&self, id: i64) -> Result<()> {
        Ok(self.db().delete_playlist(id)?)
    }

    /// La portada de una lista: su número, `liked`, `history` o `mostPlayed`.
    pub fn list_face(&self, list: String) -> Result<Face> {
        Ok(self.db().list_face(&list)?)
    }

    /// Apunta qué canción suena desde una lista. Dice si es otra que antes.
    pub fn heard_in_list(&self, list: String, track: i64) -> Result<bool> {
        Ok(self.db().heard_in_list(&list, track)?)
    }

    /// Pone una portada de `store_cover`, con su color, o vuelve a la automática.
    pub fn set_list_cover(
        &self,
        list: String,
        cover: Option<String>,
        color: Option<u32>,
    ) -> Result<()> {
        let cover = cover.zip(color).map(|(name, color)| Cover { name, color });
        Ok(self.db().set_list_cover(&list, cover.as_ref())?)
    }

    /// Añade al final las que no estén ya. Devuelve cuántas entraron.
    pub fn add_to_playlist(&self, id: i64, tracks: Vec<i64>) -> Result<u32> {
        Ok(self.db().add_to_playlist(id, &tracks)?)
    }

    pub fn remove_from_playlist(&self, id: i64, track: i64) -> Result<()> {
        Ok(self.db().remove_from_playlist(id, track)?)
    }

    /// Pone `track` justo antes de `before`, o al final.
    pub fn move_in_playlist(&self, id: i64, track: i64, before: Option<i64>) -> Result<()> {
        Ok(self.db().move_in_playlist(id, track, before)?)
    }

    pub fn add_play(&self, id: i64, at_ms: i64) -> Result<()> {
        Ok(self.db().add_play(id, at_ms)?)
    }

    pub fn clear_history(&self) -> Result<()> {
        Ok(self.db().clear_history()?)
    }

    pub fn save_session(&self, session: Session) -> Result<()> {
        Ok(self.db().save_session(&session)?)
    }

    pub fn save_position(&self, at: u32, position_ms: u32) -> Result<()> {
        Ok(self.db().save_position(at, position_ms)?)
    }

    pub fn settings(&self) -> Result<HashMap<String, String>> {
        Ok(self.db().settings()?)
    }

    pub fn set_setting(&self, key: String, value: String) -> Result<()> {
        Ok(self.db().set_setting(&key, &value)?)
    }

    pub fn session(&self) -> Result<Option<Session>> {
        Ok(self.db().session()?)
    }

    /// `given`: el archivo de letra, si el sistema no deja leerlo por su ruta.
    pub fn lyrics(&self, id: i64, path: String, given: Option<Vec<u8>>) -> Result<Option<Lyrics>> {
        Ok(scanner::lyrics_for(
            &self.db(),
            id,
            Path::new(&path),
            given,
        )?)
    }

    /// La huella de cómo suena, para reconocerla. `None` si no se puede leer su formato.
    pub fn fingerprint(&self, id: i64) -> Result<Option<String>> {
        // Sin retener la base de datos mientras se oye.
        let found = self.db().tracks_by_id(&[id])?;
        Ok(found
            .first()
            .and_then(|t| sound::fingerprint(Path::new(&t.path))))
    }

    /// El texto de esa letra, para editarlo.
    pub fn lyrics_text(
        &self,
        id: i64,
        path: String,
        given: Option<Vec<u8>>,
    ) -> Result<Option<String>> {
        let found = scanner::lyrics_and_text(&self.db(), id, Path::new(&path), given)?;
        Ok(found.map(|(_, text)| text))
    }

    /// Lo que hay en un archivo de letra. `None` si no lo es.
    pub fn read_lyrics(&self, bytes: Vec<u8>) -> Option<String> {
        let text = reading::decode(&bytes);
        let readable = !text.contains('\0') && !reading::parse(&text).lines.is_empty();
        readable.then_some(text)
    }

    /// La que escribe el usuario; sin `text`, la quita. `false` si no se puede leer.
    pub fn set_own_lyrics(&self, id: i64, text: Option<String>) -> Result<bool> {
        if text
            .as_ref()
            .is_some_and(|t| reading::parse(t).lines.is_empty())
        {
            return Ok(false);
        }
        self.db().set_own_lyrics(id, text.as_deref())?;
        Ok(true)
    }

    /// Si toca buscarla en Internet sin que el usuario lo pida.
    pub fn online_lyrics_due(&self, id: i64, now_ms: i64) -> Result<bool> {
        Ok(self.db().online_lyrics_due(id, now_ms)?)
    }

    /// Sin `text`, no hay: no se vuelve a buscar sola hasta `again_ms`.
    pub fn set_online_lyrics(&self, id: i64, text: Option<String>, again_ms: i64) -> Result<()> {
        Ok(self.db().set_online_lyrics(id, text.as_deref(), again_ms)?)
    }

    /// Corrige datos en la biblioteca. Ponerlos en los archivos es otro paso, que puede fallar.
    pub fn fix_tracks(&self, fixes: Vec<Fix>) -> Result<()> {
        let fixes: Vec<_> = fixes.into_iter().map(CoreFix::from).collect();
        Ok(self.db().fix_tracks(&fixes)?)
    }

    /// Pone en su archivo lo corregido de una canción o, con `restore`, deja el de antes.
    pub fn save(&self, id: i64, restore: bool) -> Result<Outcome> {
        let staged = match self.prepare(id, restore, None)? {
            Ok(staged) => staged,
            Err(why) => return Ok(why),
        };
        if staged.place().is_err() {
            return Ok(Outcome::Locked);
        }
        self.db().settle(&staged)?;
        staged.finish();
        Ok(Outcome::Done)
    }

    /// Como `save`, pero solo lo prepara: en Android lo pone en su sitio otro, y después se
    /// llama a `settle`.
    pub fn stage(&self, id: i64, restore: bool) -> Result<Ready> {
        let staged = match self.prepare(id, restore, Some(&self.room))? {
            Ok(staged) => staged,
            Err(outcome) => {
                return Ok(Ready {
                    outcome,
                    song: String::new(),
                    fresh: String::new(),
                    kept: String::new(),
                })
            }
        };
        let ready = Ready {
            outcome: Outcome::Done,
            song: staged.song().to_string_lossy().into_owned(),
            fresh: staged.fresh().to_string_lossy().into_owned(),
            kept: staged.kept().to_string_lossy().into_owned(),
        };
        self.staged().insert(id, staged);
        Ok(ready)
    }

    /// `placed`: si el archivo preparado llegó entero a su sitio.
    pub fn settle(&self, id: i64, placed: bool) -> Result<()> {
        let Some(staged) = self.staged().remove(&id) else {
            return Ok(());
        };
        if placed {
            self.db().settle(&staged)?;
            staged.finish();
        } else {
            staged.give_up();
        }
        Ok(())
    }

    /// Lleva su archivo a la papelera y la quita de la biblioteca. Con `done`, el archivo ya lo
    /// ha quitado el sistema. `false` si no se pudo.
    pub fn discard(&self, id: i64, done: bool) -> Result<bool> {
        let Some(path) = self.db().path(id)? else {
            return Ok(false);
        };
        let gone = done || discard::discard(Path::new(&path));
        if gone {
            self.db().hide(id)?;
        }
        Ok(gone)
    }

    fn prepare(
        &self,
        id: i64,
        restore: bool,
        room: Option<&Path>,
    ) -> Result<std::result::Result<Staged, Outcome>> {
        let Some(job) = self.db().job(id)? else {
            return Ok(Err(Outcome::Nothing));
        };
        // Sin el cerrojo: mientras tanto se puede seguir usando la biblioteca.
        let staged = saver::stage(job, restore, &self.covers, room);
        if matches!(staged, Err(Outcome::Changed)) {
            self.db().forget_original(id)?;
        }
        Ok(staged)
    }

    /// Las que se quedaron a medias porque la app se cerró mientras las guardaba.
    pub fn cut_short(&self) -> Result<Vec<i64>> {
        let job = |id| self.db().job(id).ok().flatten();
        Ok(saver::cut_short(&self.room, job)?)
    }

    /// Quita lo corregido que no llegó a su archivo.
    pub fn undo_fixes(&self, ids: Vec<i64>) -> Result<()> {
        Ok(self.db().undo_fixes(&ids)?)
    }

    /// Las que tienen datos corregidos que no están en su archivo.
    pub fn unsaved(&self) -> Result<Vec<i64>> {
        Ok(self.db().unsaved()?)
    }

    /// Las que los tienen en su archivo, y se puede volver al de antes.
    pub fn saved(&self) -> Result<Vec<i64>> {
        Ok(self.db().saved()?)
    }

    /// Guarda una carátula. Devuelve su nombre y su color, o `None` si no es una imagen.
    pub fn store_cover(&self, bytes: Vec<u8>) -> Result<Option<(String, u32)>> {
        let cover = Artwork::new(&self.covers)?.store(&bytes);
        Ok(cover.map(|c| (c.name, c.color)))
    }

    /// Guarda una imagen para el fondo de la app. Devuelve su nombre, o `None` si no es una imagen.
    pub fn store_wide(&self, bytes: Vec<u8>) -> Result<Option<String>> {
        let image = Artwork::new(&self.covers)?.store_wide(&bytes);
        Ok(image.map(|c| c.name))
    }

    /// Reparte canciones por álbumes; las que no tienen, de una en una.
    pub fn groups(&self, ids: Vec<i64>) -> Result<Vec<Vec<i64>>> {
        Ok(self.db().groups(&ids)?)
    }

    /// Lo que se puede elegir para buscar sus datos. Con `lacking`, solo a lo que le falta algo.
    pub fn choices(&self, by: By, lacking: bool) -> Result<Vec<Choice>> {
        Ok(self.db().choices(by, lacking)?)
    }

    /// Apunta que se buscaron juntas. `found` queda pendiente de revisar.
    pub fn save_lookup(&self, ids: Vec<i64>, at_ms: i64, found: Option<String>) -> Result<()> {
        Ok(self.db().save_lookup(&ids, at_ms, found.as_deref())?)
    }

    /// Lo encontrado que falta por revisar.
    pub fn lookups(&self) -> Result<Vec<String>> {
        Ok(self.db().lookups()?)
    }

    pub fn lyrics_delay(&self, id: i64) -> Result<i32> {
        Ok(self.db().lyrics_delay(id)?)
    }

    pub fn set_lyrics_delay(&self, id: i64, ms: i32) -> Result<()> {
        Ok(self.db().set_lyrics_delay(id, ms)?)
    }

    /// Pone la biblioteca al día. Usa otra conexión para que la lista siga respondiendo.
    ///
    /// Con `files`, la lista que da el sistema; sin ella, las carpetas elegidas.
    pub fn scan(&self, files: Option<Vec<String>>, events: StreamSink<ScanEvent>) {
        let _one = self.scanning.lock().unwrap_or_else(|e| e.into_inner());
        self.stop.store(false, Ordering::Relaxed);
        let paths = |list: Vec<String>| list.into_iter().map(PathBuf::from).collect();
        let (mut done, mut total) = (0, 0);
        let result = Db::open(&self.file).and_then(|mut db| {
            let source = match files {
                Some(files) => Source::Files(paths(files)),
                None => Source::Folders(paths(db.roots()?)),
            };
            scanner::scan(&mut db, &source, &self.covers, |p| {
                (done, total) = (p.done, p.total);
                let event = ScanEvent {
                    done,
                    total,
                    summary: None,
                };
                events.add(event).is_ok() && !self.stop.load(Ordering::Relaxed)
            })
        });
        // Si Dart ya no escucha, no hay a quién avisar.
        let _ = match result {
            Ok(summary) => events.add(ScanEvent {
                done,
                total,
                summary: Some(summary),
            }),
            Err(e) => events.add_error(anyhow::Error::from(e)),
        };
    }

    #[frb(sync)]
    pub fn stop_scan(&self) {
        self.stop.store(true, Ordering::Relaxed);
    }

    fn staged(&self) -> MutexGuard<'_, HashMap<i64, Staged>> {
        self.staged.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn db(&self) -> MutexGuard<'_, Db> {
        self.db.lock().unwrap_or_else(|e| e.into_inner())
    }
}

// Copias para el generador. Si el núcleo cambia y esto no, deja de compilar.

#[frb(mirror(Track))]
pub struct _Track {
    pub id: i64,
    pub path: String,
    pub title: String,
    pub artist: String,
    pub album: String,
    pub album_artist: String,
    pub genre: String,
    pub year: Option<u32>,
    pub track_no: Option<u32>,
    pub disc_no: Option<u32>,
    pub duration_ms: u32,
    pub cover: Option<String>,
    pub color: Option<u32>,
    pub liked: bool,
}

#[frb(mirror(Sort))]
pub enum _Sort {
    Title,
    Artist,
    Album,
    RecentlyAdded,
    Own,
}

#[frb(mirror(Outcome))]
pub enum _Outcome {
    Done,
    Nothing,
    Format,
    Locked,
    Changed,
    Broken,
}

#[frb(mirror(By))]
pub enum _By {
    Song,
    Album,
    Artist,
    Folder,
}

#[frb(mirror(Choice))]
pub struct _Choice {
    pub name: String,
    pub detail: String,
    pub cover: Option<String>,
    pub ids: Vec<i64>,
}

#[frb(mirror(Summary))]
pub struct _Summary {
    pub added: u32,
    pub updated: u32,
    pub moved: u32,
    pub missing: u32,
    pub unreadable: u32,
    pub cancelled: bool,
}

#[frb(mirror(Lyrics))]
pub struct _Lyrics {
    pub synced: bool,
    pub lines: Vec<Line>,
    pub online: bool,
    pub own: bool,
}

#[frb(mirror(Line))]
pub struct _Line {
    pub start_ms: u32,
    pub text: String,
    pub words: Vec<Word>,
}

#[frb(mirror(Word))]
pub struct _Word {
    pub start_ms: u32,
    pub text: String,
}

pub enum FilterKind {
    All,
    Liked,
    Album,
    Artist,
    Folder,
    Playlist,
    History,
    MostPlayed,
}

/// Qué canciones se quieren. `value` es la clave del álbum, el artista o la carpeta, o el número
/// de la lista.
pub struct Filter {
    pub kind: FilterKind,
    pub value: String,
}

impl From<Filter> for db::Filter {
    fn from(f: Filter) -> Self {
        match f.kind {
            FilterKind::All => Self::All,
            FilterKind::Liked => Self::Liked,
            FilterKind::Album => Self::Album(f.value),
            FilterKind::Artist => Self::Artist(f.value),
            FilterKind::Folder => Self::Folder(f.value),
            // Un número que no lo es no coincide con ninguna lista.
            FilterKind::Playlist => Self::Playlist(f.value.parse().unwrap_or(-1)),
            FilterKind::History => Self::History,
            FilterKind::MostPlayed => Self::MostPlayed,
        }
    }
}

#[frb(mirror(Album))]
pub struct _Album {
    pub key: String,
    pub title: String,
    pub artist: String,
    pub year: Option<u32>,
    pub tracks: u32,
    pub cover: Option<String>,
    pub color: Option<u32>,
}

#[frb(mirror(Artist))]
pub struct _Artist {
    pub name: String,
    pub tracks: u32,
    pub albums: u32,
    pub cover: Option<String>,
    pub color: Option<u32>,
}

#[frb(mirror(Folder))]
pub struct _Folder {
    pub path: String,
    pub tracks: u32,
    pub cover: Option<String>,
    pub color: Option<u32>,
}

#[frb(mirror(Playlist))]
pub struct _Playlist {
    pub id: i64,
    pub name: String,
    pub tracks: u32,
    pub cover: Option<String>,
    pub color: Option<u32>,
    pub fixed: bool,
}

#[frb(mirror(Face))]
pub struct _Face {
    pub cover: Option<String>,
    pub color: Option<u32>,
    pub fixed: bool,
}

#[frb(mirror(Session))]
pub struct _Session {
    pub queue: Vec<i64>,
    pub unshuffled: Vec<i64>,
    pub at: u32,
    pub position_ms: u32,
    pub repeat: u8,
    pub list: Option<String>,
}
