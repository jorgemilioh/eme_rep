//! Etiquetas de un archivo de audio.

use std::{fs::File, io::BufReader, path::Path};

use lofty::{
    config::ParseOptions,
    file::{AudioFile, FileType, TaggedFile, TaggedFileExt},
    picture::PictureType,
    probe::Probe,
    tag::{ItemKey, Tag},
};

use crate::artwork::Cover;

#[derive(Debug, Clone, Default)]
pub struct Tags {
    pub title: String,
    pub artist: String,
    pub album: String,
    pub album_artist: String,
    pub genre: String,
    pub year: Option<u32>,
    pub track_no: Option<u32>,
    pub disc_no: Option<u32>,
    pub duration_ms: u32,
    pub lyrics: Option<String>,
    pub cover: Option<Cover>,
}

/// Lo leído de un archivo. `picture` son los bytes de la carátula incrustada.
pub struct Reading {
    pub tags: Tags,
    pub picture: Option<Vec<u8>>,
    /// `false` si el archivo está dañado o no se entiende; queda solo su nombre.
    pub readable: bool,
}

pub fn read(path: &Path) -> Reading {
    read_as(path, path)
}

/// Lee `path` como si se llamara `name`: una copia de trabajo tiene otro nombre.
pub fn read_as(path: &Path, name: &Path) -> Reading {
    let (guess_artist, guess_title) = from_file_name(name);
    let Some(file) = parse(path, name) else {
        let tags = Tags {
            title: guess_title,
            artist: guess_artist,
            ..Tags::default()
        };
        return Reading {
            tags,
            picture: None,
            readable: false,
        };
    };

    // Un MP3 puede llevar varios bloques de etiquetas: gana el principal y los demás rellenan.
    let all: Vec<&Tag> = file
        .primary_tag()
        .into_iter()
        .chain(
            file.tags()
                .iter()
                .filter(|t| Some(t.tag_type()) != file.primary_tag().map(Tag::tag_type)),
        )
        .collect();
    let text = |key: ItemKey| -> String {
        all.iter()
            .filter_map(|t| t.get_string(key))
            .map(|s| s.trim_matches(|c: char| c.is_whitespace() || c == '\0'))
            .find(|s| !s.is_empty())
            .unwrap_or_default()
            .to_owned()
    };
    // Un cero es la forma que tienen algunos programas de no poner nada.
    let number = |key: ItemKey| leading_number(&text(key)).filter(|n| *n > 0);

    let mut title = text(ItemKey::TrackTitle);
    let mut artist = text(ItemKey::TrackArtist);
    if title.is_empty() {
        title = guess_title;
        if artist.is_empty() {
            artist = guess_artist;
        }
    }
    let lyrics = [ItemKey::Lyrics, ItemKey::UnsyncLyrics]
        .into_iter()
        .map(&text)
        .find(|l| !l.is_empty());
    let pictures = || all.iter().flat_map(|t| t.pictures());
    let picture = pictures()
        .find(|p| p.pic_type() == PictureType::CoverFront)
        .or_else(|| pictures().next())
        .map(|p| p.data().to_vec());

    let tags = Tags {
        title,
        artist,
        album: text(ItemKey::AlbumTitle),
        album_artist: text(ItemKey::AlbumArtist),
        genre: text(ItemKey::Genre),
        year: number(ItemKey::RecordingDate).or_else(|| number(ItemKey::Year)),
        track_no: number(ItemKey::TrackNumber),
        disc_no: number(ItemKey::DiscNumber),
        duration_ms: u32::try_from(file.properties().duration().as_millis()).unwrap_or(u32::MAX),
        lyrics,
        cover: None,
    };
    Reading {
        tags,
        picture,
        readable: true,
    }
}

pub fn parse(path: &Path, name: &Path) -> Option<TaggedFile> {
    let file = BufReader::new(File::open(path).ok()?);
    let probe = match FileType::from_path(name) {
        Some(kind) => Probe::with_file_type(file, kind),
        None => Probe::new(file),
    };
    let probe = probe.options(ParseOptions::new()).guess_file_type().ok()?;
    probe.read().ok()
}

/// `3/12` da 3 y `2019-05-01` da 2019.
fn leading_number(text: &str) -> Option<u32> {
    let end = text
        .find(|c: char| !c.is_ascii_digit())
        .unwrap_or(text.len());
    text[..end].parse().ok()
}

/// `03 - Artista - Título.mp3` da (Artista, Título).
fn from_file_name(path: &Path) -> (String, String) {
    let stem = path
        .file_stem()
        .map(|s| s.to_string_lossy().into_owned())
        .unwrap_or_default();
    let digits = stem.bytes().take_while(u8::is_ascii_digit).count();
    let rest = stem[digits..].trim_start_matches(['.', '-', '_', ' ']);
    // Hasta tres cifras y un separador son el número de pista; "1979" es un título.
    let numbered = (1..=3).contains(&digits)
        && !rest.is_empty()
        && stem[digits..].starts_with(['.', '-', '_', ' ']);
    let name = if numbered { rest } else { stem.as_str() };
    match name.split_once(" - ") {
        Some((artist, title)) if !artist.trim().is_empty() && !title.trim().is_empty() => {
            (artist.trim().to_owned(), title.trim().to_owned())
        }
        _ => (String::new(), name.trim().to_owned()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn deduce_por_el_nombre() {
        let of = |s: &str| from_file_name(Path::new(s));
        let pair = |a: &str, t: &str| (a.to_owned(), t.to_owned());
        assert_eq!(
            of("03 - Café Tacvba - Eres.mp3"),
            pair("Café Tacvba", "Eres")
        );
        assert_eq!(of("07. Ñu.flac"), pair("", "Ñu"));
        assert_eq!(of("1979.mp3"), pair("", "1979"));
        assert_eq!(of("99.mp3"), pair("", "99"));
        assert_eq!(of("a-ha.mp3"), pair("", "a-ha"));
    }

    #[test]
    fn numeros_con_total_y_fechas() {
        assert_eq!(leading_number("3/12"), Some(3));
        assert_eq!(leading_number("2019-05-01"), Some(2019));
        assert_eq!(leading_number(""), None);
    }
}
