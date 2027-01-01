//! Biblioteca en SQLite. Es la única parte que escribe en disco los datos del usuario.

use std::{collections::HashMap, path::Path};

use rusqlite::{Connection, OptionalExtension, Row, params, types::Value};

use crate::{
    artwork::Cover,
    error::Result,
    order,
    saver::{Job, Staged, Undo},
    scanner,
    tags::Tags,
};

const SCHEMA_VERSION: i64 = 11;

const SCHEMA: &str = "
CREATE TABLE track (
    id           INTEGER PRIMARY KEY,
    path         TEXT    NOT NULL UNIQUE,
    size         INTEGER NOT NULL,
    modified_ms  INTEGER NOT NULL,
    title        TEXT    NOT NULL,
    artist       TEXT    NOT NULL DEFAULT '',
    album        TEXT    NOT NULL DEFAULT '',
    album_artist TEXT    NOT NULL DEFAULT '',
    genre        TEXT    NOT NULL DEFAULT '',
    year         INTEGER,
    track_no     INTEGER,
    disc_no      INTEGER,
    duration_ms  INTEGER NOT NULL DEFAULT 0,
    cover        TEXT,
    color        INTEGER,
    lyrics       TEXT,
    added_ms     INTEGER NOT NULL,
    liked        INTEGER NOT NULL DEFAULT 0,
    -- El archivo ya no está. La fila se guarda para no perder el favorito si vuelve.
    missing      INTEGER NOT NULL DEFAULT 0,
    -- La ruta hasta la última barra, incluida.
    dir       TEXT GENERATED ALWAYS AS (rtrim(path, replace(replace(path, '/', ''), '\\', ''))) STORED,
    -- Sin artista de álbum, dos discos con el mismo nombre se distinguen por su carpeta.
    album_key TEXT GENERATED ALWAYS AS (
        CASE WHEN album = '' THEN NULL ELSE lower(album) || char(31) ||
            CASE WHEN album_artist <> '' THEN lower(album_artist) ELSE dir END
        END) STORED
);
CREATE TABLE root (path TEXT PRIMARY KEY) WITHOUT ROWID;
CREATE INDEX track_title  ON track(missing, title COLLATE HUMANO, id);
CREATE INDEX track_artist ON track(missing, artist COLLATE HUMANO, album COLLATE HUMANO, disc_no, track_no, id);
CREATE INDEX track_album  ON track(missing, album COLLATE HUMANO, album_key, disc_no, track_no, id);
CREATE INDEX track_added  ON track(missing, added_ms DESC, id);
CREATE INDEX track_group  ON track(album_key);
CREATE INDEX track_dir    ON track(dir);

CREATE VIRTUAL TABLE track_fts USING fts5(
    title, artist, album, album_artist, genre,
    content='track', content_rowid='id',
    tokenize=\"unicode61 remove_diacritics 2\", prefix='1 2 3'
);
CREATE TRIGGER track_ai AFTER INSERT ON track BEGIN
    INSERT INTO track_fts(rowid, title, artist, album, album_artist, genre)
    VALUES (new.id, new.title, new.artist, new.album, new.album_artist, new.genre);
END;
CREATE TRIGGER track_ad AFTER DELETE ON track BEGIN
    INSERT INTO track_fts(track_fts, rowid, title, artist, album, album_artist, genre)
    VALUES ('delete', old.id, old.title, old.artist, old.album, old.album_artist, old.genre);
END;
CREATE TRIGGER track_au AFTER UPDATE OF title, artist, album, album_artist, genre ON track BEGIN
    INSERT INTO track_fts(track_fts, rowid, title, artist, album, album_artist, genre)
    VALUES ('delete', old.id, old.title, old.artist, old.album, old.album_artist, old.genre);
    INSERT INTO track_fts(rowid, title, artist, album, album_artist, genre)
    VALUES (new.id, new.title, new.artist, new.album, new.album_artist, new.genre);
END;
";

/// Lo que el usuario crea y no se puede volver a sacar de los archivos.
const USER_SCHEMA: &str = "
CREATE TABLE playlist (
    id   INTEGER PRIMARY KEY,
    name TEXT NOT NULL
);
CREATE TABLE playlist_track (
    playlist_id INTEGER NOT NULL REFERENCES playlist(id) ON DELETE CASCADE,
    track_id    INTEGER NOT NULL REFERENCES track(id) ON DELETE CASCADE,
    position    INTEGER NOT NULL,
    PRIMARY KEY (playlist_id, track_id)
) WITHOUT ROWID;
CREATE INDEX playlist_order ON playlist_track(playlist_id, position);
CREATE TABLE play (
    track_id INTEGER NOT NULL REFERENCES track(id) ON DELETE CASCADE,
    at_ms    INTEGER NOT NULL
);
CREATE INDEX play_track ON play(track_id, at_ms);
-- La cola tal como se dejó; una sola fila.
CREATE TABLE session (
    id          INTEGER PRIMARY KEY CHECK (id = 1),
    queue       TEXT    NOT NULL,
    unshuffled  TEXT    NOT NULL,
    at          INTEGER NOT NULL,
    position_ms INTEGER NOT NULL,
    repeat      INTEGER NOT NULL
);
";

/// Lo que el usuario corrige cuando la letra no va a la par.
const LYRICS_SCHEMA: &str = "
CREATE TABLE lyrics_delay (
    track_id INTEGER PRIMARY KEY REFERENCES track(id) ON DELETE CASCADE,
    ms       INTEGER NOT NULL
);
";

/// La letra traída de Internet. Sin texto, no se encontró o el usuario la quitó.
const ONLINE_LYRICS_SCHEMA: &str = "
CREATE TABLE lyrics_online (
    track_id INTEGER PRIMARY KEY REFERENCES track(id) ON DELETE CASCADE,
    text     TEXT,
    -- Desde cuándo tiene sentido volver a buscarla sin que el usuario lo pida.
    again_ms INTEGER NOT NULL
);
";

/// La letra que el usuario escribe o pega en la app.
const OWN_LYRICS_SCHEMA: &str = "
CREATE TABLE lyrics_own (
    track_id INTEGER PRIMARY KEY REFERENCES track(id) ON DELETE CASCADE,
    text     TEXT NOT NULL
);
";

/// Los datos corregidos que aún no están en su archivo.
const FIX_SCHEMA: &str = "
CREATE TABLE fix (
    track_id     INTEGER NOT NULL REFERENCES track(id) ON DELETE CASCADE,
    -- 0: lo que dice el archivo. 1: lo que lo sustituye; NULL deja lo del archivo.
    kind         INTEGER NOT NULL,
    title        TEXT,
    artist       TEXT,
    album        TEXT,
    album_artist TEXT,
    genre        TEXT,
    year         INTEGER,
    track_no     INTEGER,
    disc_no      INTEGER,
    cover        TEXT,
    color        INTEGER,
    PRIMARY KEY (track_id, kind)
) WITHOUT ROWID;
-- Lo que ya se buscó, para no repetirlo.
CREATE TABLE lookup (
    track_id INTEGER PRIMARY KEY REFERENCES track(id) ON DELETE CASCADE,
    at_ms    INTEGER NOT NULL,
    -- Lo encontrado, pendiente de revisar. Solo en la primera canción de cada álbum.
    found    TEXT
);
";

/// Cómo volver al archivo que había antes de guardar en él lo corregido.
const ORIGINAL_SCHEMA: &str = "
CREATE TABLE original (
    track_id INTEGER PRIMARY KEY REFERENCES track(id) ON DELETE CASCADE,
    was      BLOB NOT NULL,
    now      BLOB NOT NULL,
    patch    BLOB NOT NULL
);
";

/// Preferencias de la app.
/// Carpetas que el usuario no quiere ver, con todo lo que tengan dentro.
const HIDDEN_SCHEMA: &str = "CREATE TABLE hidden (path TEXT PRIMARY KEY) WITHOUT ROWID;";

/// La portada de cada lista: la imagen que le pone el usuario o, si no hay, la de la última canción
/// que se escuchó desde ella. `list` es el número de la lista, o `liked`, `history` o `mostPlayed`.
const LIST_SCHEMA: &str = "
CREATE TABLE list_face (
    list  TEXT PRIMARY KEY,
    heard INTEGER REFERENCES track(id) ON DELETE SET NULL,
    cover TEXT,
    color INTEGER
) WITHOUT ROWID;
ALTER TABLE session ADD COLUMN list TEXT;
";

const SETTING_SCHEMA: &str = "
CREATE TABLE setting (
    key   TEXT PRIMARY KEY,
    value TEXT NOT NULL
) WITHOUT ROWID;
";

const COLUMNS: &str = "t.id, t.path, t.title, t.artist, t.album, t.album_artist, t.genre, t.year, \
                       t.track_no, t.disc_no, t.duration_ms, t.cover, t.color, t.liked";

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Track {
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
    /// Nombre base de la carátula en la carpeta de carátulas.
    pub cover: Option<String>,
    /// Color de la carátula, `0xRRGGBB`.
    pub color: Option<u32>,
    pub liked: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Sort {
    Title,
    Artist,
    Album,
    RecentlyAdded,
    /// El de cada filtro: las listas, por posición; el historial, por fecha; las más
    /// escuchadas, por veces. En los demás, por título.
    Own,
}

impl Sort {
    fn sql(self, filter: &Filter) -> &'static str {
        match self {
            Sort::Title => "t.title COLLATE HUMANO, t.id",
            Sort::Artist => {
                "t.artist COLLATE HUMANO, t.album COLLATE HUMANO, t.disc_no, t.track_no, t.id"
            }
            Sort::Album => "t.album COLLATE HUMANO, t.album_key, t.disc_no, t.track_no, t.id",
            Sort::RecentlyAdded => "t.added_ms DESC, t.id",
            Sort::Own => match filter {
                Filter::Playlist(_) => "p.position",
                Filter::History => "h.last DESC, t.id",
                Filter::MostPlayed => "h.times DESC, h.last DESC, t.id",
                _ => "t.title COLLATE HUMANO, t.id",
            },
        }
    }
}

/// Datos nuevos de una canción. Lo que sea `None` se queda como está; un texto vacío o un cero
/// quitan lo que haya, salvo el título, que no puede faltar.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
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
    pub cover: Option<Cover>,
}

/// Cómo se eligen las canciones para buscar sus datos.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum By {
    Song,
    Album,
    Artist,
    Folder,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Choice {
    pub name: String,
    pub detail: String,
    pub cover: Option<String>,
    /// Sus canciones: todas, o las que se pidieron.
    pub ids: Vec<i64>,
}

/// Qué canciones se quieren.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Filter {
    All,
    Liked,
    /// `Album::key`.
    Album(String),
    /// `Artist::name`.
    Artist(String),
    /// `Folder::path`.
    Folder(String),
    /// `Playlist::id`.
    Playlist(i64),
    /// Escuchadas, empezando por la última.
    History,
    MostPlayed,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Album {
    pub key: String,
    pub title: String,
    /// Vacío si es un disco de varios artistas.
    pub artist: String,
    pub year: Option<u32>,
    pub tracks: u32,
    pub cover: Option<String>,
    pub color: Option<u32>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Artist {
    pub name: String,
    pub tracks: u32,
    pub albums: u32,
    pub cover: Option<String>,
    pub color: Option<u32>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Playlist {
    pub id: i64,
    pub name: String,
    pub tracks: u32,
    pub cover: Option<String>,
    pub color: Option<u32>,
    /// Si la portada la puso el usuario.
    pub fixed: bool,
}

/// La portada de una lista.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Face {
    pub cover: Option<String>,
    pub color: Option<u32>,
    pub fixed: bool,
}

/// La cola y el punto en que se dejó. Las canciones son `Track::id`.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Session {
    pub queue: Vec<i64>,
    /// El orden sin mezclar; vacío si no está en aleatorio.
    pub unshuffled: Vec<i64>,
    pub at: u32,
    pub position_ms: u32,
    pub repeat: u8,
    /// La lista desde la que se puso, como en `list_face`.
    pub list: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Folder {
    pub path: String,
    pub tracks: u32,
    pub cover: Option<String>,
    pub color: Option<u32>,
}

/// Lo justo para saber si un archivo cambió sin abrirlo.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Stamp {
    pub size: i64,
    pub modified_ms: i64,
}

#[derive(Debug, Clone, Copy)]
pub(crate) struct Known {
    pub id: i64,
    pub stamp: Stamp,
    pub missing: bool,
}

pub struct Db {
    pub(crate) conn: Connection,
}

impl Db {
    pub fn open(path: &Path) -> Result<Self> {
        Self::init(Connection::open(path)?)
    }

    pub fn in_memory() -> Result<Self> {
        Self::init(Connection::open_in_memory()?)
    }

    fn init(mut conn: Connection) -> Result<Self> {
        conn.pragma_update(None, "journal_mode", "WAL")?;
        conn.pragma_update(None, "synchronous", "NORMAL")?;
        conn.pragma_update(None, "foreign_keys", true)?;
        conn.busy_timeout(std::time::Duration::from_secs(5))?;
        conn.create_collation(order::NAME, order::compare)?;
        let version: i64 = conn.query_row("PRAGMA user_version", [], |r| r.get(0))?;
        if version < SCHEMA_VERSION {
            let tx = conn.transaction()?;
            if version < 2 {
                // La versión 1 solo existió en las pruebas: se rehace al escanear.
                tx.execute_batch("DROP TABLE IF EXISTS track_fts; DROP TABLE IF EXISTS track;")?;
                tx.execute_batch(SCHEMA)?;
            }
            // Desde la 2 hay datos del usuario: solo se añade.
            if version < 3 {
                tx.execute_batch(USER_SCHEMA)?;
            }
            if version < 4 {
                tx.execute_batch(SETTING_SCHEMA)?;
            }
            if version < 5 {
                tx.execute_batch(LYRICS_SCHEMA)?;
            }
            if version < 6 {
                tx.execute_batch(ONLINE_LYRICS_SCHEMA)?;
            }
            if version < 7 {
                tx.execute_batch(FIX_SCHEMA)?;
            }
            if version < 8 {
                tx.execute_batch(ORIGINAL_SCHEMA)?;
            }
            if version < 9 {
                tx.execute_batch(OWN_LYRICS_SCHEMA)?;
            }
            if version < 10 {
                tx.execute_batch(HIDDEN_SCHEMA)?;
            }
            if version < 11 {
                tx.execute_batch(LIST_SCHEMA)?;
            }
            tx.pragma_update(None, "user_version", SCHEMA_VERSION)?;
            tx.commit()?;
        }
        Ok(Self { conn })
    }

    pub fn count(&self, filter: &Filter) -> Result<u32> {
        let (from, wanted, arg) = filter.sql();
        let sql = format!("SELECT count(*) FROM track t {from} WHERE t.missing = 0 AND {wanted}");
        Ok(self
            .conn
            .prepare_cached(&sql)?
            .query_row([arg], |r| r.get(0))?)
    }

    pub fn tracks(
        &self,
        filter: &Filter,
        sort: Sort,
        offset: u32,
        limit: u32,
    ) -> Result<Vec<Track>> {
        let order = sort.sql(filter);
        let (from, wanted, arg) = filter.sql();
        let sql = format!(
            "SELECT {COLUMNS} FROM track t {from} WHERE t.missing = 0 AND {wanted} \
             ORDER BY {order} LIMIT ?2 OFFSET ?3"
        );
        let mut stmt = self.conn.prepare_cached(&sql)?;
        let rows = stmt.query_map(params![arg, limit, offset], read_track)?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    pub fn albums(&self) -> Result<Vec<Album>> {
        self.list(
            "SELECT album_key, min(album),
                    CASE WHEN max(album_artist) <> '' THEN max(album_artist)
                         WHEN count(DISTINCT artist) = 1 THEN max(artist) ELSE '' END,
                    max(year), count(*), max(cover || ':' || color)
             FROM track WHERE missing = 0 AND album_key IS NOT NULL
             GROUP BY album_key ORDER BY min(album) COLLATE HUMANO, album_key",
            |r| {
                let (cover, color) = read_cover(r, 5)?;
                Ok(Album {
                    key: r.get(0)?,
                    title: r.get(1)?,
                    artist: r.get(2)?,
                    year: r.get(3)?,
                    tracks: r.get(4)?,
                    cover,
                    color,
                })
            },
        )
    }

    pub fn artists(&self) -> Result<Vec<Artist>> {
        self.list(
            "SELECT min(artist), count(*), count(DISTINCT album_key), max(cover || ':' || color)
             FROM track WHERE missing = 0 AND artist <> ''
             GROUP BY artist COLLATE HUMANO ORDER BY artist COLLATE HUMANO",
            |r| {
                let (cover, color) = read_cover(r, 3)?;
                Ok(Artist {
                    name: r.get(0)?,
                    tracks: r.get(1)?,
                    albums: r.get(2)?,
                    cover,
                    color,
                })
            },
        )
    }

    /// Carpetas que tienen canciones dentro, sin contar las de sus subcarpetas.
    pub fn folders(&self) -> Result<Vec<Folder>> {
        self.list(
            "SELECT dir, count(*), max(cover || ':' || color) FROM track WHERE missing = 0
             GROUP BY dir ORDER BY dir COLLATE HUMANO",
            |r| {
                let (cover, color) = read_cover(r, 2)?;
                Ok(Folder {
                    path: r.get(0)?,
                    tracks: r.get(1)?,
                    cover,
                    color,
                })
            },
        )
    }

    /// Las que existan, en el orden pedido. `CROSS` obliga a SQLite a partir de la lista: por su
    /// cuenta recorría la lista entera por cada canción.
    pub fn tracks_by_id(&self, ids: &[i64]) -> Result<Vec<Track>> {
        let sql = format!(
            "SELECT {COLUMNS} FROM json_each(?1) j CROSS JOIN track t ON t.id = j.value \
             WHERE t.missing = 0 ORDER BY j.key"
        );
        let mut stmt = self.conn.prepare_cached(&sql)?;
        let rows = stmt.query_map([to_json(ids)], read_track)?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    pub fn playlists(&self) -> Result<Vec<Playlist>> {
        self.list(
            "SELECT l.id, l.name, count(t.id),
                    coalesce(f.cover || ':' || f.color,
                        (SELECT c.cover || ':' || c.color FROM playlist_track q
                         JOIN track c ON c.id = q.track_id
                         WHERE q.playlist_id = l.id AND c.missing = 0 AND c.cover IS NOT NULL
                         ORDER BY c.id IS f.heard DESC, q.position LIMIT 1)),
                    f.cover IS NOT NULL
             FROM playlist l
             LEFT JOIN list_face f ON f.list = CAST(l.id AS TEXT)
             LEFT JOIN playlist_track p ON p.playlist_id = l.id
             LEFT JOIN track t ON t.id = p.track_id AND t.missing = 0
             GROUP BY l.id ORDER BY l.name COLLATE HUMANO, l.id",
            |r| {
                let (cover, color) = read_cover(r, 3)?;
                Ok(Playlist {
                    id: r.get(0)?,
                    name: r.get(1)?,
                    tracks: r.get(2)?,
                    cover,
                    color,
                    fixed: r.get(4)?,
                })
            },
        )
    }

    pub fn create_playlist(&self, name: &str) -> Result<i64> {
        self.conn
            .execute("INSERT INTO playlist (name) VALUES (?1)", [name])?;
        Ok(self.conn.last_insert_rowid())
    }

    pub fn rename_playlist(&self, id: i64, name: &str) -> Result<()> {
        self.conn.execute(
            "UPDATE playlist SET name = ?2 WHERE id = ?1",
            params![id, name],
        )?;
        Ok(())
    }

    pub fn delete_playlist(&self, id: i64) -> Result<()> {
        self.conn
            .execute("DELETE FROM playlist WHERE id = ?1", [id])?;
        self.conn
            .execute("DELETE FROM list_face WHERE list = CAST(?1 AS TEXT)", [id])?;
        Ok(())
    }

    /// La portada de una lista, dicha como en `list_face`.
    pub fn list_face(&self, list: &str) -> Result<Face> {
        let saved: Option<(Option<i64>, Option<String>, Option<u32>)> = self
            .conn
            .prepare_cached("SELECT heard, cover, color FROM list_face WHERE list = ?1")?
            .query_row([list], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))
            .optional()?;
        let (heard, cover, color) = saved.unwrap_or_default();
        if cover.is_some() {
            return Ok(Face {
                cover,
                color,
                fixed: true,
            });
        }
        let Some(filter) = Filter::of_list(list) else {
            return Ok(Face::default());
        };
        let order = Sort::Own.sql(&filter);
        let (from, wanted, arg) = filter.sql();
        let found = self
            .conn
            .prepare_cached(&format!(
                "SELECT t.cover || ':' || t.color FROM track t {from}
                 WHERE t.missing = 0 AND t.cover IS NOT NULL AND {wanted}
                 ORDER BY t.id IS ?2 DESC, {order} LIMIT 1"
            ))?
            .query_row(params![arg, heard], |r| read_cover(r, 0))
            .optional()?;
        let (cover, color) = found.unwrap_or_default();
        Ok(Face {
            cover,
            color,
            fixed: false,
        })
    }

    /// Apunta qué canción suena desde una lista, si está en ella. Dice si es otra que antes.
    pub fn heard_in_list(&self, list: &str, track: i64) -> Result<bool> {
        let Some(filter) = Filter::of_list(list) else {
            return Ok(false);
        };
        let (from, wanted, arg) = filter.sql();
        let changed = self
            .conn
            .prepare_cached(&format!(
                "INSERT INTO list_face (list, heard)
                 SELECT ?2, t.id FROM track t {from} WHERE t.id = ?3 AND {wanted}
                 ON CONFLICT (list) DO UPDATE SET heard = excluded.heard
                 WHERE heard IS NOT excluded.heard"
            ))?
            .execute(params![arg, list, track])?;
        Ok(changed > 0)
    }

    /// Pone una portada fija o, sin ella, vuelve a la automática.
    pub fn set_list_cover(&self, list: &str, cover: Option<&Cover>) -> Result<()> {
        self.conn.execute(
            "INSERT INTO list_face (list, cover, color) VALUES (?1, ?2, ?3)
             ON CONFLICT (list) DO UPDATE SET cover = excluded.cover, color = excluded.color",
            params![list, cover.map(|c| &c.name), cover.map(|c| c.color)],
        )?;
        Ok(())
    }

    /// Añade al final las que no estén ya. Devuelve cuántas entraron.
    pub fn add_to_playlist(&self, id: i64, tracks: &[i64]) -> Result<u32> {
        let added = self.conn.execute(
            "INSERT OR IGNORE INTO playlist_track (playlist_id, track_id, position)
             SELECT ?1, value, key + 1 + (SELECT coalesce(max(position), -1)
                                          FROM playlist_track WHERE playlist_id = ?1)
             FROM json_each(?2) ORDER BY key",
            params![id, to_json(tracks)],
        )?;
        Ok(added as u32)
    }

    pub fn remove_from_playlist(&self, id: i64, track: i64) -> Result<()> {
        self.conn.execute(
            "DELETE FROM playlist_track WHERE playlist_id = ?1 AND track_id = ?2",
            [id, track],
        )?;
        Ok(())
    }

    /// Pone `track` justo antes de `before`, o al final si es `None`.
    pub fn move_in_playlist(&mut self, id: i64, track: i64, before: Option<i64>) -> Result<()> {
        let tx = self.conn.transaction()?;
        let mut order: Vec<i64> = tx
            .prepare_cached(
                "SELECT track_id FROM playlist_track WHERE playlist_id = ?1 ORDER BY position",
            )?
            .query_map([id], |r| r.get(0))?
            .collect::<rusqlite::Result<_>>()?;
        if before == Some(track) || !order.contains(&track) {
            return Ok(());
        }
        order.retain(|t| *t != track);
        let to = before
            .and_then(|b| order.iter().position(|t| *t == b))
            .unwrap_or(order.len());
        order.insert(to, track);
        tx.execute(
            "UPDATE playlist_track SET position = j.key FROM json_each(?2) j
             WHERE playlist_id = ?1 AND track_id = j.value",
            params![id, to_json(&order)],
        )?;
        Ok(tx.commit()?)
    }

    /// Apunta que se escuchó.
    pub fn add_play(&self, id: i64, at_ms: i64) -> Result<()> {
        self.conn.execute(
            "INSERT INTO play (track_id, at_ms) SELECT id, ?2 FROM track WHERE id = ?1",
            [id, at_ms],
        )?;
        Ok(())
    }

    pub fn clear_history(&self) -> Result<()> {
        self.conn.execute_batch(
            "DELETE FROM play;
             UPDATE list_face SET heard = NULL WHERE list IN ('history', 'mostPlayed');",
        )?;
        Ok(())
    }

    pub fn save_session(&self, s: &Session) -> Result<()> {
        self.conn.execute(
            "INSERT OR REPLACE INTO session (id, queue, unshuffled, at, position_ms, repeat, list)
             VALUES (1, ?1, ?2, ?3, ?4, ?5, ?6)",
            params![
                to_json(&s.queue),
                to_json(&s.unshuffled),
                s.at,
                s.position_ms,
                s.repeat,
                s.list
            ],
        )?;
        Ok(())
    }

    /// Solo por dónde va, que cambia mucho más que la cola.
    pub fn save_position(&self, at: u32, position_ms: u32) -> Result<()> {
        self.conn.execute(
            "UPDATE session SET at = ?1, position_ms = ?2",
            [at, position_ms],
        )?;
        Ok(())
    }

    /// Cuánto se retrasa la letra de una canción; negativo, se adelanta.
    pub fn lyrics_delay(&self, id: i64) -> Result<i32> {
        Ok(self
            .conn
            .query_row(
                "SELECT ms FROM lyrics_delay WHERE track_id = ?1",
                [id],
                |r| r.get(0),
            )
            .optional()?
            .unwrap_or(0))
    }

    pub fn online_lyrics(&self, id: i64) -> Result<Option<String>> {
        Ok(self
            .conn
            .query_row(
                "SELECT text FROM lyrics_online WHERE track_id = ?1",
                [id],
                |r| r.get(0),
            )
            .optional()?
            .flatten())
    }

    /// Si nunca se buscó, o ya ha pasado bastante.
    pub fn online_lyrics_due(&self, id: i64, now_ms: i64) -> Result<bool> {
        let again: Option<i64> = self
            .conn
            .query_row(
                "SELECT again_ms FROM lyrics_online WHERE track_id = ?1",
                [id],
                |r| r.get(0),
            )
            .optional()?;
        Ok(again.is_none_or(|ms| ms <= now_ms))
    }

    pub fn set_online_lyrics(&self, id: i64, text: Option<&str>, again_ms: i64) -> Result<()> {
        self.conn.execute(
            "INSERT INTO lyrics_online (track_id, text, again_ms) VALUES (?1, ?2, ?3)
             ON CONFLICT(track_id) DO UPDATE SET
                 text = excluded.text, again_ms = excluded.again_ms",
            params![id, text, again_ms],
        )?;
        Ok(())
    }

    pub fn own_lyrics(&self, id: i64) -> Result<Option<String>> {
        Ok(self
            .conn
            .query_row(
                "SELECT text FROM lyrics_own WHERE track_id = ?1",
                [id],
                |r| r.get(0),
            )
            .optional()?)
    }

    /// Sin `text`, la quita.
    pub fn set_own_lyrics(&self, id: i64, text: Option<&str>) -> Result<()> {
        match text {
            Some(text) => self.conn.execute(
                "INSERT INTO lyrics_own (track_id, text) VALUES (?1, ?2)
                 ON CONFLICT(track_id) DO UPDATE SET text = excluded.text",
                params![id, text],
            )?,
            None => self
                .conn
                .execute("DELETE FROM lyrics_own WHERE track_id = ?1", [id])?,
        };
        Ok(())
    }

    pub fn set_lyrics_delay(&self, id: i64, ms: i32) -> Result<()> {
        self.conn.execute(
            "INSERT INTO lyrics_delay (track_id, ms) VALUES (?1, ?2)
             ON CONFLICT(track_id) DO UPDATE SET ms = excluded.ms",
            params![id, ms],
        )?;
        Ok(())
    }

    pub fn settings(&self) -> Result<HashMap<String, String>> {
        self.conn
            .prepare_cached("SELECT key, value FROM setting")?
            .query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?
            .collect::<rusqlite::Result<_>>()
            .map_err(Into::into)
    }

    pub fn set_setting(&self, key: &str, value: &str) -> Result<()> {
        self.conn.execute(
            "INSERT INTO setting (key, value) VALUES (?1, ?2)
             ON CONFLICT(key) DO UPDATE SET value = excluded.value",
            [key, value],
        )?;
        Ok(())
    }

    pub fn session(&self) -> Result<Option<Session>> {
        Ok(self
            .conn
            .query_row(
                "SELECT queue, unshuffled, at, position_ms, repeat, list FROM session",
                [],
                |r| {
                    Ok(Session {
                        queue: from_json(r.get(0)?),
                        unshuffled: from_json(r.get(1)?),
                        at: r.get(2)?,
                        position_ms: r.get(3)?,
                        repeat: r.get(4)?,
                        list: r.get(5)?,
                    })
                },
            )
            .optional()?)
    }

    /// Carpetas elegidas por el usuario.
    pub fn roots(&self) -> Result<Vec<String>> {
        self.list("SELECT path FROM root ORDER BY path COLLATE HUMANO", |r| {
            r.get(0)
        })
    }

    pub fn add_root(&self, path: &str) -> Result<()> {
        self.conn
            .execute("INSERT OR IGNORE INTO root VALUES (?1)", [path])?;
        Ok(())
    }

    pub fn remove_root(&self, path: &str) -> Result<()> {
        self.conn
            .execute("DELETE FROM root WHERE path = ?1", [path])?;
        Ok(())
    }

    pub fn hidden(&self) -> Result<Vec<String>> {
        self.list(
            "SELECT path FROM hidden ORDER BY path COLLATE HUMANO",
            |r| r.get(0),
        )
    }

    /// Oculta una carpeta y lo que tenga dentro, sin tocar sus archivos ni perder sus datos.
    /// Devuelve las canciones que han dejado de verse.
    pub fn hide_folder(&self, path: &str) -> Result<Vec<i64>> {
        let hidden = self.hidden()?;
        if !inside(&hidden, Path::new(path)) {
            // Las de dentro ya van con ella: sueltas, enseñarlas no haría nada.
            let this = [path.to_owned()];
            for inner in hidden.iter().filter(|h| inside(&this, Path::new(h))) {
                self.show_folder(inner)?;
            }
            self.conn
                .execute("INSERT INTO hidden VALUES (?1)", [path])?;
        }
        self.keep_hidden()
    }

    /// Sus canciones vuelven con el siguiente escaneo.
    pub fn show_folder(&self, path: &str) -> Result<()> {
        self.conn
            .execute("DELETE FROM hidden WHERE path = ?1", [path])?;
        Ok(())
    }

    /// Aparta las que se vean de las carpetas ocultas, como si su archivo ya no estuviera.
    pub(crate) fn keep_hidden(&self) -> Result<Vec<i64>> {
        let hidden = self.hidden()?;
        if hidden.is_empty() {
            return Ok(Vec::new());
        }
        let seen: Vec<(i64, String)> = self
            .list("SELECT id, path FROM track WHERE missing = 0", |r| {
                Ok((r.get(0)?, r.get(1)?))
            })?;
        let ids: Vec<i64> = seen
            .into_iter()
            .filter(|(_, path)| inside(&hidden, Path::new(path)))
            .map(|(id, _)| id)
            .collect();
        let list = to_json(&ids);
        self.conn.execute(
            "UPDATE track SET missing = 1 WHERE id IN (SELECT value FROM json_each(?1))",
            [list],
        )?;
        Ok(ids)
    }

    fn list<T>(
        &self,
        sql: &str,
        read: impl FnMut(&Row<'_>) -> rusqlite::Result<T>,
    ) -> Result<Vec<T>> {
        let mut stmt = self.conn.prepare_cached(sql)?;
        let rows = stmt.query_map([], read)?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    /// Busca por el comienzo de cada palabra, sin importar tildes ni mayúsculas.
    pub fn search(&self, text: &str, limit: u32) -> Result<Vec<Track>> {
        let Some(query) = fts_query(text) else {
            return Ok(Vec::new());
        };
        // El título pesa más que el artista, y este más que el álbum.
        let sql = format!(
            "SELECT {COLUMNS} FROM track_fts f JOIN track t ON t.id = f.rowid \
             WHERE track_fts MATCH ?1 AND t.missing = 0 \
             ORDER BY bm25(track_fts, 10.0, 6.0, 4.0, 3.0, 1.0), t.id LIMIT ?2"
        );
        let mut stmt = self.conn.prepare_cached(&sql)?;
        let rows = stmt.query_map(params![query, limit], read_track)?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    pub fn set_liked(&self, id: i64, liked: bool) -> Result<()> {
        self.conn.execute(
            "UPDATE track SET liked = ?2 WHERE id = ?1",
            params![id, liked],
        )?;
        Ok(())
    }

    /// Corrige datos en la biblioteca. Ponerlos en el archivo es otro paso, que puede fallar.
    pub fn fix_tracks(&mut self, fixes: &[Fix]) -> Result<()> {
        // Igual que se leerá del archivo.
        let clean = |text: &Option<String>| {
            let text: String = text.as_ref()?.chars().filter(|c| !c.is_control()).collect();
            Some(text.trim().to_owned())
        };
        let tx = self.conn.transaction()?;
        for f in fixes {
            tx.prepare_cached(&format!(
                "INSERT OR IGNORE INTO fix (track_id, kind, {FIXED})
                 SELECT id, 0, {FIXED} FROM track WHERE id = ?1"
            ))?
            .execute([f.id])?;
            // La carátula y su color van juntos.
            tx.prepare_cached(&format!(
                "INSERT INTO fix (track_id, kind, {FIXED})
                 VALUES (?1, 1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11)
                 ON CONFLICT(track_id, kind) DO UPDATE SET {}",
                each(|c| format!("{c} = coalesce(excluded.{c}, {c})"))
            ))?
            .execute(params![
                f.id,
                clean(&f.title).filter(|t| !t.is_empty()),
                clean(&f.artist),
                clean(&f.album),
                clean(&f.album_artist),
                clean(&f.genre),
                f.year,
                f.track_no,
                f.disc_no,
                f.cover.as_ref().map(|c| &c.name),
                f.cover.as_ref().map(|c| c.color),
            ])?;
            put_fix(&tx, f.id)?;
            // Con otros datos, la letra que no se encontró puede aparecer.
            tx.prepare_cached("DELETE FROM lyrics_online WHERE track_id = ?1 AND text IS NULL")?
                .execute([f.id])?;
        }
        tx.commit()?;
        Ok(())
    }

    /// Quita lo corregido que no llegó a su archivo.
    pub fn undo_fixes(&mut self, ids: &[i64]) -> Result<()> {
        let tx = self.conn.transaction()?;
        for id in ids {
            tx.prepare_cached("DELETE FROM fix WHERE track_id = ?1 AND kind = 1")?
                .execute([id])?;
            put_fix(&tx, *id)?;
            tx.prepare_cached("DELETE FROM fix WHERE track_id = ?1")?
                .execute([id])?;
        }
        tx.commit()?;
        Ok(())
    }

    /// Las que tienen datos corregidos que no están en su archivo.
    pub fn unsaved(&self) -> Result<Vec<i64>> {
        self.list(
            "SELECT f.track_id FROM fix f JOIN track t ON t.id = f.track_id
             WHERE f.kind = 1 AND t.missing = 0 ORDER BY t.album COLLATE HUMANO, t.id",
            |r| r.get(0),
        )
    }

    /// Las que los tienen en su archivo, y se puede volver al de antes.
    pub fn saved(&self) -> Result<Vec<i64>> {
        self.list(
            "SELECT o.track_id FROM original o JOIN track t ON t.id = o.track_id
             WHERE t.missing = 0 ORDER BY t.album COLLATE HUMANO, t.id",
            |r| r.get(0),
        )
    }

    pub fn path(&self, id: i64) -> Result<Option<String>> {
        Ok(self
            .conn
            .query_row("SELECT path FROM track WHERE id = ?1", [id], |r| r.get(0))
            .optional()?)
    }

    /// El usuario ha tirado su archivo. Como al escanear, la fila se queda por si vuelve.
    pub fn hide(&self, id: i64) -> Result<()> {
        self.conn
            .execute("UPDATE track SET missing = 1 WHERE id = ?1", [id])?;
        Ok(())
    }

    /// Lo que hace falta para guardar una canción en su archivo.
    pub fn job(&self, id: i64) -> Result<Option<Job>> {
        let Some(path) = self.path(id)? else {
            return Ok(None);
        };
        let fix = self
            .conn
            .query_row(
                &format!("SELECT {FIXED} FROM fix WHERE track_id = ?1 AND kind = 1"),
                [id],
                |r| {
                    let cover: Option<String> = r.get(8)?;
                    let color: Option<u32> = r.get(9)?;
                    Ok(Fix {
                        id,
                        title: r.get(0)?,
                        artist: r.get(1)?,
                        album: r.get(2)?,
                        album_artist: r.get(3)?,
                        genre: r.get(4)?,
                        year: r.get(5)?,
                        track_no: r.get(6)?,
                        disc_no: r.get(7)?,
                        cover: cover.zip(color).map(|(name, color)| Cover { name, color }),
                    })
                },
            )
            .optional()?;
        let undo = self
            .conn
            .query_row(
                "SELECT was, now, patch FROM original WHERE track_id = ?1",
                [id],
                |r| {
                    Ok(Undo {
                        was: r.get(0)?,
                        now: r.get(1)?,
                        patch: r.get(2)?,
                    })
                },
            )
            .optional()?;
        Ok(Some(Job {
            id,
            path,
            fix,
            undo,
        }))
    }

    /// El archivo ya es el nuevo: lo que dice es lo que vale.
    pub fn settle(&mut self, done: &Staged) -> Result<()> {
        let stamp = scanner::stamp(done.song())?;
        let tx = self.conn.transaction()?;
        tx.execute("DELETE FROM fix WHERE track_id = ?1", [done.id])?;
        upsert(&tx, &done.path, stamp, &done.tags, scanner::now_ms())?;
        match &done.undo {
            Some(u) => tx.execute(
                "INSERT OR REPLACE INTO original (track_id, was, now, patch)
                 VALUES (?1, ?2, ?3, ?4)",
                params![done.id, u.was, u.now, u.patch],
            )?,
            None => tx.execute("DELETE FROM original WHERE track_id = ?1", [done.id])?,
        };
        Ok(tx.commit()?)
    }

    /// Otro programa ha cambiado el archivo: ya no hay a qué volver.
    pub fn forget_original(&self, id: i64) -> Result<()> {
        self.conn
            .execute("DELETE FROM original WHERE track_id = ?1", [id])?;
        Ok(())
    }

    /// Reparte canciones por álbumes; las que no tienen, de una en una.
    pub fn groups(&self, ids: &[i64]) -> Result<Vec<Vec<i64>>> {
        let mut stmt = self.conn.prepare_cached(
            "SELECT group_concat(t.id ORDER BY t.disc_no, t.track_no, t.id)
             FROM json_each(?1) j CROSS JOIN track t ON t.id = j.value
             WHERE t.missing = 0
             GROUP BY coalesce(t.album_key, t.id)
             ORDER BY min(t.album) = '', min(t.album) COLLATE HUMANO, min(t.id)",
        )?;
        let rows = stmt.query_map([to_json(ids)], |r| r.get(0))?;
        rows.map(|ids| Ok(from_json(ids?))).collect()
    }

    /// Lo que se puede elegir para buscar sus datos. Con `lacking`, solo a lo que le falta algo;
    /// un álbum cuenta entero, que es como se busca.
    pub fn choices(&self, by: By, lacking: bool) -> Result<Vec<Choice>> {
        const LACKS: &str = "(artist = '' OR album = '' OR genre = '' OR year IS NULL
                              OR track_no IS NULL OR cover IS NULL)";
        // Nombre, detalle, cuáles, cómo se juntan y en qué orden.
        let (name, detail, which, group, order) = match by {
            By::Song => ("title", "artist", "1", "id", "title COLLATE HUMANO, id"),
            By::Album => (
                "min(album)",
                "CASE WHEN max(album_artist) <> '' THEN max(album_artist)
                      WHEN count(DISTINCT artist) = 1 THEN max(artist) ELSE '' END",
                "album_key IS NOT NULL",
                "album_key",
                "min(album) COLLATE HUMANO, album_key",
            ),
            By::Artist => (
                "min(artist)",
                "''",
                "artist <> ''",
                "artist COLLATE HUMANO",
                "artist COLLATE HUMANO",
            ),
            By::Folder => ("dir", "''", "1", "dir", "dir COLLATE HUMANO"),
        };
        let part = if matches!(by, By::Album) { "1" } else { LACKS };
        let sql = format!(
            "SELECT {name}, {detail}, max(cover),
                    group_concat(id ORDER BY id) FILTER (WHERE ?1 = 0 OR {part})
             FROM track WHERE missing = 0 AND {which}
             GROUP BY {group} HAVING ?1 = 0 OR max{LACKS} ORDER BY {order}"
        );
        let mut stmt = self.conn.prepare_cached(&sql)?;
        let rows = stmt.query_map([lacking], |r| {
            Ok(Choice {
                name: r.get(0)?,
                detail: r.get(1)?,
                cover: r.get(2)?,
                ids: from_json(r.get(3)?),
            })
        })?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    /// Apunta que se buscó un álbum o una canción. `found` queda pendiente de revisar.
    pub fn save_lookup(&mut self, ids: &[i64], at_ms: i64, found: Option<&str>) -> Result<()> {
        let tx = self.conn.transaction()?;
        for (i, id) in ids.iter().enumerate() {
            tx.prepare_cached(
                "INSERT OR REPLACE INTO lookup (track_id, at_ms, found) VALUES (?1, ?2, ?3)",
            )?
            .execute(params![id, at_ms, found.filter(|_| i == 0)])?;
        }
        tx.commit()?;
        Ok(())
    }

    /// Lo encontrado que falta por revisar.
    pub fn lookups(&self) -> Result<Vec<String>> {
        self.list(
            "SELECT l.found FROM lookup l JOIN track t ON t.id = l.track_id
             WHERE l.found IS NOT NULL AND t.missing = 0
             ORDER BY t.album = '', t.album COLLATE HUMANO, t.title COLLATE HUMANO, t.id",
            |r| r.get(0),
        )
    }

    /// Letra guardada dentro del propio archivo.
    pub fn embedded_lyrics(&self, id: i64) -> Result<Option<String>> {
        let found = self
            .conn
            .query_row("SELECT lyrics FROM track WHERE id = ?1", [id], |r| r.get(0))
            .optional()?;
        Ok(found.flatten())
    }

    pub(crate) fn known(&self) -> Result<HashMap<String, Known>> {
        let mut stmt = self
            .conn
            .prepare("SELECT path, id, size, modified_ms, missing FROM track")?;
        let rows = stmt.query_map([], |r| {
            Ok((
                r.get(0)?,
                Known {
                    id: r.get(1)?,
                    stamp: Stamp {
                        size: r.get(2)?,
                        modified_ms: r.get(3)?,
                    },
                    missing: r.get(4)?,
                },
            ))
        })?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }
}

/// Si `path` está en una de `folders`, a cualquier profundidad.
pub(crate) fn inside(folders: &[String], path: &Path) -> bool {
    folders.iter().any(|f| path.starts_with(f))
}

const PLAYED: &str = "JOIN (SELECT track_id, count(*) AS times, max(at_ms) AS last FROM play \
                      GROUP BY track_id) h ON h.track_id = t.id";

impl Filter {
    /// Lo que hay en una lista, dicha como en `list_face`.
    fn of_list(list: &str) -> Option<Self> {
        Some(match list {
            "liked" => Self::Liked,
            "history" => Self::History,
            "mostPlayed" => Self::MostPlayed,
            id => Self::Playlist(id.parse().ok()?),
        })
    }

    /// Unión, condición y su dato, `?1`. Las que no usan dato lo mencionan igual para que
    /// siempre exista.
    fn sql(&self) -> (&'static str, &'static str, Value) {
        const ANY: &str = "?1 IS NULL";
        let text = |s: &String| Value::Text(s.clone());
        match self {
            Self::All => ("", ANY, Value::Null),
            Self::Liked => ("", "t.liked = 1 AND ?1 IS NULL", Value::Null),
            Self::Album(key) => ("", "t.album_key = ?1", text(key)),
            Self::Artist(name) => ("", "t.artist = ?1 COLLATE HUMANO", text(name)),
            Self::Folder(path) => ("", "t.dir = ?1", text(path)),
            Self::Playlist(id) => (
                "JOIN playlist_track p ON p.track_id = t.id",
                "p.playlist_id = ?1",
                Value::Integer(*id),
            ),
            Self::History | Self::MostPlayed => (PLAYED, ANY, Value::Null),
        }
    }
}

const FIXED: &str =
    "title, artist, album, album_artist, genre, year, track_no, disc_no, cover, color";

fn each(sql: impl Fn(&str) -> String) -> String {
    let all: Vec<_> = FIXED.split(", ").map(sql).collect();
    all.join(", ")
}

/// Deja en `track` lo del archivo con lo completado por encima. Sin arreglo, no hace nada.
fn put_fix(conn: &Connection, id: i64) -> Result<()> {
    conn.prepare_cached(&format!(
        "UPDATE track SET {}
         FROM fix f LEFT JOIN fix n ON n.track_id = f.track_id AND n.kind = 1
         WHERE f.track_id = track.id AND f.kind = 0 AND track.id = ?1",
        each(|c| match c {
            "year" | "track_no" | "disc_no" => format!("{c} = nullif(coalesce(n.{c}, f.{c}), 0)"),
            _ => format!("{c} = coalesce(n.{c}, f.{c})"),
        })
    ))?
    .execute([id])?;
    Ok(())
}

/// Tras releer un archivo con datos completados: lo leído pasa a ser lo original.
pub(crate) fn refix(conn: &Connection, path: &str) -> Result<()> {
    let id: Option<i64> = conn
        .prepare_cached(
            "SELECT f.track_id FROM fix f JOIN track t ON t.id = f.track_id
             WHERE t.path = ?1 AND f.kind = 0",
        )?
        .query_row([path], |r| r.get(0))
        .optional()?;
    let Some(id) = id else { return Ok(()) };
    conn.prepare_cached(&format!(
        "INSERT OR REPLACE INTO fix (track_id, kind, {FIXED})
         SELECT id, 0, {FIXED} FROM track WHERE id = ?1"
    ))?
    .execute([id])?;
    put_fix(conn, id)
}

fn from_json(ids: String) -> Vec<i64> {
    ids.trim_matches(['[', ']'])
        .split(',')
        .filter_map(|id| id.parse().ok())
        .collect()
}

fn to_json(ids: &[i64]) -> String {
    let ids: Vec<String> = ids.iter().map(i64::to_string).collect();
    format!("[{}]", ids.join(","))
}

/// Carátula y color vienen juntos para que sean de la misma canción.
fn read_cover(r: &Row<'_>, at: usize) -> rusqlite::Result<(Option<String>, Option<u32>)> {
    let joined: Option<String> = r.get(at)?;
    Ok(match joined.as_deref().and_then(|j| j.split_once(':')) {
        Some((cover, color)) => (Some(cover.to_owned()), color.parse().ok()),
        None => (None, None),
    })
}

/// Guarda o actualiza un archivo sin tocar su favorito ni su fecha de alta.
pub(crate) fn upsert(
    conn: &Connection,
    path: &str,
    stamp: Stamp,
    tags: &Tags,
    now_ms: i64,
) -> Result<()> {
    conn.prepare_cached(
        "INSERT INTO track (path, size, modified_ms, title, artist, album, album_artist, genre,
                            year, track_no, disc_no, duration_ms, cover, color, lyrics, added_ms)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?16)
         ON CONFLICT(path) DO UPDATE SET
            size = excluded.size, modified_ms = excluded.modified_ms, title = excluded.title,
            artist = excluded.artist, album = excluded.album, album_artist = excluded.album_artist,
            genre = excluded.genre, year = excluded.year, track_no = excluded.track_no,
            disc_no = excluded.disc_no, duration_ms = excluded.duration_ms, cover = excluded.cover,
            color = excluded.color, lyrics = excluded.lyrics, missing = 0",
    )?
    .execute(params![
        path,
        stamp.size,
        stamp.modified_ms,
        tags.title,
        tags.artist,
        tags.album,
        tags.album_artist,
        tags.genre,
        tags.year,
        tags.track_no,
        tags.disc_no,
        tags.duration_ms,
        tags.cover.as_ref().map(|c| &c.name),
        tags.cover.as_ref().map(|c| c.color),
        tags.lyrics,
        now_ms,
    ])?;
    Ok(())
}

fn read_track(r: &Row<'_>) -> rusqlite::Result<Track> {
    Ok(Track {
        id: r.get(0)?,
        path: r.get(1)?,
        title: r.get(2)?,
        artist: r.get(3)?,
        album: r.get(4)?,
        album_artist: r.get(5)?,
        genre: r.get(6)?,
        year: r.get(7)?,
        track_no: r.get(8)?,
        disc_no: r.get(9)?,
        duration_ms: r.get(10)?,
        cover: r.get(11)?,
        color: r.get(12)?,
        liked: r.get(13)?,
    })
}

/// Cada palabra va entre comillas, así nada de lo que se escriba es sintaxis de FTS5.
fn fts_query(text: &str) -> Option<String> {
    let terms: Vec<String> = text
        .split(|c: char| !c.is_alphanumeric())
        .filter(|w| !w.is_empty())
        .map(|w| format!("\"{w}\"*"))
        .collect();
    (!terms.is_empty()).then(|| terms.join(" "))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn add(db: &Db, path: &str, title: &str, artist: &str, album: &str) {
        let tags = Tags {
            title: title.into(),
            artist: artist.into(),
            album: album.into(),
            ..Tags::default()
        };
        upsert(
            &db.conn,
            path,
            Stamp {
                size: 1,
                modified_ms: 1,
            },
            &tags,
            1,
        )
        .unwrap();
    }

    fn titles(tracks: Vec<Track>) -> Vec<String> {
        tracks.into_iter().map(|t| t.title).collect()
    }

    #[test]
    fn leer_muchas_por_su_numero_no_recorre_la_lista_cada_vez() {
        let db = Db::in_memory().unwrap();
        db.conn.execute_batch("BEGIN").unwrap();
        for i in 0..5000 {
            add(&db, &format!("{i}.mp3"), &format!("C{i}"), "A", "B");
        }
        db.conn.execute_batch("COMMIT").unwrap();
        let ids: Vec<i64> = (1..=5000).rev().collect();
        let start = std::time::Instant::now();
        let found = db.tracks_by_id(&ids).unwrap();
        db.groups(&ids).unwrap();
        // Bien son centésimas; recorriéndola cada vez, varios segundos.
        assert!(start.elapsed().as_millis() < 1000, "{:?}", start.elapsed());
        assert!(found.iter().map(|t| t.id).eq(ids));
    }

    #[test]
    fn al_actualizar_no_se_pierde_lo_del_usuario() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("b.db");
        {
            // Como la dejó la versión 0.3.0 de la app.
            let db = Db::open(&path).unwrap();
            db.conn
                .execute_batch(
                    "DROP TABLE setting; DROP TABLE lyrics_delay; DROP TABLE lyrics_online;
                     DROP TABLE fix; DROP TABLE lookup; DROP TABLE original;
                     DROP TABLE lyrics_own; DROP TABLE hidden;
                     DROP TABLE list_face; ALTER TABLE session DROP COLUMN list;
                     PRAGMA user_version = 3;",
                )
                .unwrap();
            db.create_playlist("Viaje").unwrap();
        }
        let db = Db::open(&path).unwrap();
        assert_eq!(db.playlists().unwrap()[0].name, "Viaje");
        db.set_setting("reproductor", "vinilo").unwrap();
        db.set_setting("reproductor", "poster").unwrap();
        drop(db);
        let saved = Db::open(&path).unwrap().settings().unwrap();
        assert_eq!(saved["reproductor"], "poster");
    }

    #[test]
    fn busca_sin_tildes_y_por_prefijo() {
        let db = Db::in_memory().unwrap();
        add(&db, "a", "Corazón partío", "Alejandro Sanz", "Más");
        add(&db, "b", "Otra", "Corazones", "X");
        assert_eq!(
            titles(db.search("corazon", 10).unwrap()),
            ["Corazón partío", "Otra"]
        );
        assert_eq!(
            titles(db.search("SANZ cora", 10).unwrap()),
            ["Corazón partío"]
        );
        assert!(db.search("zzz", 10).unwrap().is_empty());
    }

    #[test]
    fn la_busqueda_admite_cualquier_texto() {
        let db = Db::in_memory().unwrap();
        add(&db, "a", "AC/DC \"en vivo\"", "", "");
        for s in [
            "", "  ", "\"", "*", "AND", "a OR", "title:", "(", "-", "ac/dc", "NEAR(",
        ] {
            db.search(s, 10).unwrap();
        }
        assert_eq!(db.search("ac/dc", 10).unwrap().len(), 1);
    }

    #[test]
    fn actualizar_conserva_id_y_favorito() {
        let db = Db::in_memory().unwrap();
        add(&db, "a", "Viejo", "", "");
        let id = db.tracks(&Filter::All, Sort::Title, 0, 1).unwrap()[0].id;
        db.set_liked(id, true).unwrap();
        add(&db, "a", "Nuevo", "", "");
        let all = db.tracks(&Filter::All, Sort::Title, 0, 10).unwrap();
        assert_eq!((all.len(), all[0].id, all[0].liked), (1, id, true));
        assert_eq!(all[0].title, "Nuevo");
        assert!(db.search("viejo", 10).unwrap().is_empty());
        assert_eq!(db.search("nuevo", 10).unwrap().len(), 1);
    }

    #[test]
    fn rehace_la_base_de_las_pruebas() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("b.db");
        let old = Connection::open(&file).unwrap();
        old.execute_batch(
            "CREATE TABLE track (id INTEGER PRIMARY KEY, path TEXT, title TEXT);
             CREATE VIRTUAL TABLE track_fts USING fts5(title, content='track');
             CREATE TRIGGER track_ai AFTER INSERT ON track BEGIN SELECT 1; END;
             PRAGMA user_version = 1;",
        )
        .unwrap();
        drop(old);
        add(&Db::open(&file).unwrap(), "a", "Uno", "", "");
        // La segunda vez ya no se toca.
        assert_eq!(Db::open(&file).unwrap().count(&Filter::All).unwrap(), 1);
    }

    /// Con `--ignored --nocapture`: cuánto tarda cada pantalla con 10.000 canciones.
    #[test]
    #[ignore = "solo mide tiempos"]
    fn pantallas_con_diez_mil() {
        let mut db = Db::in_memory().unwrap();
        let tx = db.conn.transaction().unwrap();
        for i in 0..10_000 {
            let (artist, album) = (i % 700, i / 12);
            let tags = Tags {
                title: format!("Canción {i}"),
                artist: format!("Artista {artist}"),
                album: format!("Álbum {album}"),
                album_artist: format!("Artista {}", album % 700),
                track_no: Some(i % 12 + 1),
                ..Tags::default()
            };
            let stamp = Stamp {
                size: 1,
                modified_ms: 1,
            };
            upsert(&tx, &format!("/m/{album}/{i}.mp3"), stamp, &tags, 1).unwrap();
        }
        tx.commit().unwrap();
        type Screen = fn(&Db) -> usize;
        let screens: [(&str, Screen); 7] = [
            ("álbumes", |db| db.albums().unwrap().len()),
            ("artistas", |db| db.artists().unwrap().len()),
            ("carpetas", |db| db.folders().unwrap().len()),
            ("título, final", |db| {
                db.tracks(&Filter::All, Sort::Title, 9800, 200)
                    .unwrap()
                    .len()
            }),
            ("artista, final", |db| {
                db.tracks(&Filter::All, Sort::Artist, 9800, 200)
                    .unwrap()
                    .len()
            }),
            ("un artista", |db| {
                let one = Filter::Artist("artista 5".into());
                db.tracks(&one, Sort::Album, 0, 99).unwrap().len()
            }),
            ("cola entera", |db| {
                db.tracks(&Filter::All, Sort::Album, 0, 10_000)
                    .unwrap()
                    .len()
            }),
        ];
        for (name, run) in screens {
            let start = std::time::Instant::now();
            let n = run(&db);
            println!("{name} ({n}): {:?}", start.elapsed());
        }
    }

    fn three() -> (Db, Vec<i64>) {
        let db = Db::in_memory().unwrap();
        for t in ["Uno", "Dos", "Tres"] {
            add(&db, t, t, "", "");
        }
        let mut all = db.tracks(&Filter::All, Sort::Title, 0, 9).unwrap();
        all.sort_by_key(|t| t.id);
        let ids = all.iter().map(|t| t.id).collect();
        (db, ids)
    }

    #[test]
    fn listas() {
        let (mut db, t) = three();
        let id = db.create_playlist("Viaje").unwrap();
        assert_eq!(db.add_to_playlist(id, &[t[2], t[0]]).unwrap(), 2);
        assert_eq!(db.add_to_playlist(id, &[t[0], t[1]]).unwrap(), 1);
        let list = Filter::Playlist(id);
        let order = |db: &Db| titles(db.tracks(&list, Sort::Own, 0, 9).unwrap());
        assert_eq!(order(&db), ["Tres", "Uno", "Dos"]);
        db.move_in_playlist(id, t[1], Some(t[2])).unwrap();
        assert_eq!(order(&db), ["Dos", "Tres", "Uno"]);
        db.move_in_playlist(id, t[1], None).unwrap();
        db.move_in_playlist(id, t[0], Some(t[0])).unwrap();
        assert_eq!(order(&db), ["Tres", "Uno", "Dos"]);
        db.remove_from_playlist(id, t[0]).unwrap();
        db.rename_playlist(id, "Coche").unwrap();
        db.create_playlist("Vacía").unwrap();
        let all: Vec<_> = db
            .playlists()
            .unwrap()
            .into_iter()
            .map(|p| (p.name, p.tracks))
            .collect();
        assert_eq!(all, [("Coche".into(), 2), ("Vacía".into(), 0)]);
        assert_eq!(db.count(&list).unwrap(), 2);
        db.delete_playlist(id).unwrap();
        assert_eq!(db.count(&list).unwrap(), 0);
        assert_eq!(db.count(&Filter::All).unwrap(), 3);
    }

    #[test]
    fn portadas_de_las_listas() {
        let (db, t) = three();
        let list = db.create_playlist("Viaje").unwrap();
        let key = list.to_string();
        db.add_to_playlist(list, &[t[0], t[1]]).unwrap();
        let face = |db: &Db| {
            let p = db.playlists().unwrap().remove(0);
            (p.cover.unwrap_or_default(), p.fixed)
        };
        assert_eq!(face(&db), (String::new(), false));
        for (id, name) in [(t[0], "uno"), (t[1], "dos"), (t[2], "tres")] {
            db.conn
                .execute(
                    "UPDATE track SET cover = ?2, color = 7 WHERE id = ?1",
                    params![id, name],
                )
                .unwrap();
        }
        // Sin haber escuchado nada, la primera.
        assert_eq!(face(&db), ("uno".into(), false));
        assert!(db.heard_in_list(&key, t[1]).unwrap());
        assert!(!db.heard_in_list(&key, t[1]).unwrap());
        assert_eq!(face(&db), ("dos".into(), false));
        // Una que se añadió a la cola desde otro sitio no cuenta.
        assert!(!db.heard_in_list(&key, t[2]).unwrap());
        assert!(!db.heard_in_list("otra", t[2]).unwrap());
        let mine = Cover {
            name: "mía".into(),
            color: 9,
        };
        db.set_list_cover(&key, Some(&mine)).unwrap();
        db.heard_in_list(&key, t[0]).unwrap();
        assert_eq!(face(&db), ("mía".into(), true));
        db.set_list_cover(&key, None).unwrap();
        assert_eq!(face(&db), ("uno".into(), false));
        // Si se quita de la lista, deja de ser su portada.
        db.remove_from_playlist(list, t[0]).unwrap();
        assert_eq!(face(&db), ("dos".into(), false));
        db.set_list_cover(&key, Some(&mine)).unwrap();
        db.delete_playlist(list).unwrap();
        assert_eq!(db.create_playlist("Otra").unwrap(), list);
        assert_eq!(face(&db), (String::new(), false));

        let own = |db: &Db, list: &str| db.list_face(list).unwrap().cover;
        assert_eq!(own(&db, "liked"), None);
        db.set_liked(t[1], true).unwrap();
        db.set_liked(t[2], true).unwrap();
        assert_eq!(own(&db, "liked").as_deref(), Some("dos"));
        db.heard_in_list("liked", t[2]).unwrap();
        assert_eq!(own(&db, "liked").as_deref(), Some("tres"));
        db.add_play(t[0], 1).unwrap();
        db.add_play(t[1], 2).unwrap();
        db.heard_in_list("history", t[0]).unwrap();
        assert_eq!(own(&db, "history").as_deref(), Some("uno"));
        assert_eq!(own(&db, "mostPlayed").as_deref(), Some("dos"));
        db.set_list_cover("history", Some(&mine)).unwrap();
        db.clear_history().unwrap();
        assert!(db.list_face("history").unwrap().fixed);
        assert_eq!(own(&db, "mostPlayed"), None);
    }

    #[test]
    fn historial_y_mas_escuchadas() {
        let (db, t) = three();
        for (id, at) in [(t[0], 10), (t[0], 20), (t[1], 30), (999, 40)] {
            db.add_play(id, at).unwrap();
        }
        let of = |f| titles(db.tracks(&f, Sort::Own, 0, 9).unwrap());
        assert_eq!(of(Filter::History), ["Dos", "Uno"]);
        assert_eq!(of(Filter::MostPlayed), ["Uno", "Dos"]);
        assert_eq!(db.count(&Filter::History).unwrap(), 2);
        db.clear_history().unwrap();
        assert!(of(Filter::History).is_empty());
    }

    #[test]
    fn recupera_la_sesion() {
        let (db, t) = three();
        assert_eq!(db.session().unwrap(), None);
        let mut s = Session {
            queue: vec![t[2], t[0]],
            unshuffled: vec![],
            at: 1,
            position_ms: 5,
            repeat: 2,
            list: Some("liked".into()),
        };
        db.save_session(&s).unwrap();
        db.save_position(0, 900).unwrap();
        (s.at, s.position_ms) = (0, 900);
        assert_eq!(db.session().unwrap(), Some(s));
        let found = db.tracks_by_id(&[t[2], 999, t[0], t[2]]).unwrap();
        assert_eq!(titles(found), ["Tres", "Uno", "Tres"]);
    }

    #[test]
    fn actualizar_la_base_conserva_favoritos() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("b.db");
        let db = Db::open(&file).unwrap();
        add(&db, "a", "Uno", "", "");
        db.set_liked(1, true).unwrap();
        // Como la dejó la versión anterior, sin las tablas nuevas.
        db.conn
            .execute_batch(
                "DROP TABLE playlist_track; DROP TABLE playlist; DROP TABLE play;
                 DROP TABLE session; DROP TABLE setting; DROP TABLE lyrics_delay;
                 DROP TABLE lyrics_online; DROP TABLE fix; DROP TABLE lookup;
                 DROP TABLE original; DROP TABLE lyrics_own; DROP TABLE hidden;
                 DROP TABLE list_face; PRAGMA user_version = 2;",
            )
            .unwrap();
        drop(db);
        let db = Db::open(&file).unwrap();
        assert_eq!(db.count(&Filter::Liked).unwrap(), 1);
        assert_eq!(db.create_playlist("x").unwrap(), 1);
    }

    #[test]
    fn el_retraso_de_la_letra_es_de_cada_cancion() {
        let db = Db::in_memory().unwrap();
        add(&db, "a", "Uno", "", "");
        assert_eq!(db.lyrics_delay(1).unwrap(), 0);
        db.set_lyrics_delay(1, 500).unwrap();
        db.set_lyrics_delay(1, -250).unwrap();
        assert_eq!(db.lyrics_delay(1).unwrap(), -250);
        assert_eq!(db.lyrics_delay(2).unwrap(), 0);
    }

    #[test]
    fn pagina_sin_repetir() {
        let db = Db::in_memory().unwrap();
        for i in 0..25 {
            add(&db, &format!("p{i}"), "Igual", "", "");
        }
        let mut ids: Vec<i64> = (0..3)
            .flat_map(|p| db.tracks(&Filter::All, Sort::Title, p * 10, 10).unwrap())
            .map(|t| t.id)
            .collect();
        ids.dedup();
        assert_eq!(ids.len(), 25);
    }
}
