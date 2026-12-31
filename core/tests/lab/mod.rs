//! Lo que comparten las pruebas: una biblioteca con archivos reales creados al vuelo.
#![allow(dead_code)]

use std::{
    fs,
    path::{Path, PathBuf},
};

use lofty::{
    config::WriteOptions,
    tag::{Accessor, Tag, TagExt, TagType},
};
use reproductor_core::{
    db::{Db, Filter, Sort, Track},
    scanner::{self, Source, Summary},
};
use tempfile::TempDir;

pub struct Lab {
    pub music: TempDir,
    pub covers: TempDir,
    pub db: Db,
}

impl Lab {
    pub fn new() -> Self {
        Self {
            music: tempfile::tempdir().unwrap(),
            covers: tempfile::tempdir().unwrap(),
            db: Db::in_memory().unwrap(),
        }
    }

    pub fn at(&self, name: &str) -> PathBuf {
        self.music.path().join(name)
    }

    pub fn scan(&mut self) -> Summary {
        let roots = Source::Folders(vec![self.music.path().to_owned()]);
        scanner::scan(&mut self.db, &roots, self.covers.path(), |_| true).unwrap()
    }

    pub fn all(&self) -> Vec<Track> {
        self.db.tracks(&Filter::All, Sort::Title, 0, 100).unwrap()
    }
}

/// WAV mono de 8 bits; `seed` cambia el tamaño para que no haya dos iguales.
pub fn wav(path: &Path, seed: u32) {
    fs::create_dir_all(path.parent().unwrap()).unwrap();
    let len = 8000 + seed * 2;
    let mut out = Vec::new();
    out.extend(b"RIFF");
    out.extend((36 + len).to_le_bytes());
    out.extend(b"WAVEfmt ");
    out.extend(16u32.to_le_bytes());
    out.extend(1u16.to_le_bytes());
    out.extend(1u16.to_le_bytes());
    out.extend(8000u32.to_le_bytes());
    out.extend(8000u32.to_le_bytes());
    out.extend(1u16.to_le_bytes());
    out.extend(8u16.to_le_bytes());
    out.extend(b"data");
    out.extend(len.to_le_bytes());
    out.resize(out.len() + len as usize, 128);
    fs::write(path, out).unwrap();
}

pub fn tag(path: &Path, title: &str, artist: &str, album: &str, extra: impl FnOnce(&mut Tag)) {
    let mut tag = Tag::new(TagType::Id3v2);
    tag.set_title(title.into());
    tag.set_artist(artist.into());
    tag.set_album(album.into());
    extra(&mut tag);
    tag.save_to_path(path, WriteOptions::default()).unwrap();
}

pub fn picture() -> Vec<u8> {
    let mut out = std::io::Cursor::new(Vec::new());
    image::RgbImage::from_pixel(400, 400, image::Rgb([30, 90, 200]))
        .write_to(&mut out, image::ImageFormat::Png)
        .unwrap();
    out.into_inner()
}
