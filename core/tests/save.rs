//! Guardar lo corregido en los archivos, y volver atrás.

use std::{env, fs, path::Path};

use lofty::{
    config::{ParseOptions, WriteOptions},
    file::AudioFile,
    id3::v2::{Frame, Id3v2Tag, Id3v2Version, PrivateFrame},
    mpeg::MpegFile,
    tag::{Accessor, ItemKey, Tag, TagExt, TagType},
};
use reproductor_core::{
    artwork::Artwork,
    db::{By, Fix},
    saver::{self, Outcome},
    tags,
};

mod lab;
use lab::*;

/// Como en Windows: se prepara al lado y se cambia de golpe.
fn save(lab: &mut Lab, id: i64, restore: bool) -> Result<(), Outcome> {
    let job = lab.db.job(id).unwrap().unwrap();
    let staged = saver::stage(job, restore, lab.covers.path(), None)?;
    staged.place()?;
    lab.db.settle(&staged).unwrap();
    staged.finish();
    Ok(())
}

fn names(dir: &Path) -> Vec<String> {
    let files = fs::read_dir(dir).unwrap();
    let mut all: Vec<_> = files
        .map(|f| f.unwrap().file_name().into_string().unwrap())
        .collect();
    all.sort();
    all
}

fn text(s: &str) -> Option<String> {
    Some(s.to_owned())
}

#[test]
fn guarda_en_el_archivo_y_vuelve_al_de_antes() {
    let mut lab = Lab::new();
    let path = lab.at("a.wav");
    wav(&path, 1);
    tag(&path, "Título", "", "Disco", |t| {
        t.insert_text(ItemKey::Genre, "Rock".into());
        t.insert_text(ItemKey::Comment, "se queda".into());
    });
    let first = fs::read(&path).unwrap();
    lab.scan();
    let id = lab.all()[0].id;
    assert_eq!(save(&mut lab, id, false), Err(Outcome::Nothing));
    assert_eq!(save(&mut lab, id, true), Err(Outcome::Nothing));

    let cover = Artwork::new(lab.covers.path()).unwrap().store(&picture());
    lab.db
        .fix_tracks(&[Fix {
            id,
            artist: text("  AC/DC\n"),
            genre: text(""),
            title: text(" "),
            year: Some(1980),
            cover,
            ..Fix::default()
        }])
        .unwrap();
    assert_eq!(lab.db.unsaved().unwrap(), [id]);
    save(&mut lab, id, false).unwrap();
    assert_eq!(lab.db.unsaved().unwrap(), []);
    assert_eq!(lab.db.saved().unwrap(), [id]);
    assert_eq!(names(lab.music.path()), ["a.wav"]);

    let read = tags::read(&path);
    let t = &read.tags;
    assert_eq!(
        (t.title.as_str(), t.artist.as_str(), t.genre.as_str()),
        ("Título", "AC/DC", "")
    );
    assert_eq!((t.album.as_str(), t.year), ("Disco", Some(1980)));
    assert!(read.picture.is_some());
    let shown = lab.all().remove(0);
    assert_eq!((shown.artist.as_str(), shown.year), ("AC/DC", Some(1980)));
    assert!(shown.cover.is_some() && shown.color.is_some());
    // Para el escáner es un archivo ya leído.
    let again = lab.scan();
    assert_eq!((again.added, again.updated, again.missing), (0, 0, 0));

    // Una segunda corrección se suma, y deshacer vuelve al del principio.
    lab.db
        .fix_tracks(&[Fix {
            id,
            title: text("Otro"),
            year: Some(0),
            ..Fix::default()
        }])
        .unwrap();
    assert_eq!(lab.all()[0].year, None);
    save(&mut lab, id, false).unwrap();
    let t = tags::read(&path).tags;
    assert_eq!(
        (t.title.as_str(), t.artist.as_str(), t.year),
        ("Otro", "AC/DC", None)
    );
    save(&mut lab, id, true).unwrap();
    assert!(fs::read(&path).unwrap() == first);
    let t = lab.all().remove(0);
    assert_eq!(
        (t.title.as_str(), t.genre.as_str(), t.cover),
        ("Título", "Rock", None)
    );
    assert_eq!(lab.db.saved().unwrap(), []);
}

#[test]
fn si_no_se_puede_el_archivo_no_se_toca() {
    let mut lab = Lab::new();
    let (locked, odd, other) = (lab.at("a.wav"), lab.at("b.wma"), lab.at("c.wav"));
    wav(&locked, 1);
    fs::write(&odd, b"no es nada").unwrap();
    wav(&other, 3);
    lab.scan();
    let ids: Vec<_> = lab.all().iter().map(|t| t.id).collect();
    for id in &ids {
        let fix = Fix {
            id: *id,
            genre: text("Rock"),
            ..Fix::default()
        };
        lab.db.fix_tracks(&[fix]).unwrap();
    }
    let mut rights = fs::metadata(&locked).unwrap().permissions();
    rights.set_readonly(true);
    fs::set_permissions(&locked, rights.clone()).unwrap();
    assert_eq!(save(&mut lab, ids[0], false), Err(Outcome::Locked));
    #[allow(clippy::permissions_set_readonly_false)]
    rights.set_readonly(false);
    fs::set_permissions(&locked, rights).unwrap();
    assert_eq!(save(&mut lab, ids[1], false), Err(Outcome::Format));
    assert_eq!(fs::read(&odd).unwrap(), b"no es nada");
    assert_eq!(lab.db.unsaved().unwrap().len(), 3);
    assert!(lab.all().iter().all(|t| t.genre == "Rock"));

    // Si después lo cambia otro programa, no se deshace lo suyo.
    save(&mut lab, ids[2], false).unwrap();
    tag(&other, "De fuera", "", "", |_| {});
    let outside = fs::read(&other).unwrap();
    assert_eq!(save(&mut lab, ids[2], true), Err(Outcome::Changed));
    assert!(fs::read(&other).unwrap() == outside);
    lab.db.forget_original(ids[2]).unwrap();
    assert_eq!(lab.db.saved().unwrap(), []);
    assert_eq!(names(lab.music.path()), ["a.wav", "b.wma", "c.wav"]);
}

#[test]
fn sin_etiquetas_conserva_lo_que_decia_el_nombre() {
    let mut lab = Lab::new();
    let path = lab.at("03 - Ñu - Aire.wav");
    wav(&path, 1);
    lab.scan();
    let id = lab.all()[0].id;
    let fix = Fix {
        id,
        genre: text("Folk"),
        ..Fix::default()
    };
    lab.db.fix_tracks(&[fix]).unwrap();
    save(&mut lab, id, false).unwrap();
    fs::rename(&path, lab.at("x.wav")).unwrap();
    let t = tags::read(&lab.at("x.wav")).tags;
    assert_eq!(
        (t.title.as_str(), t.artist.as_str(), t.genre.as_str()),
        ("Aire", "Ñu", "Folk")
    );
}

/// Android solo deja escribir encima.
#[test]
fn si_se_corta_a_la_mitad_se_recupera() {
    let mut lab = Lab::new();
    let path = lab.at("a.wav");
    wav(&path, 1);
    tag(&path, "Uno", "Alguien", "", |_| {});
    let first = fs::read(&path).unwrap();
    lab.scan();
    let id = lab.all()[0].id;
    let fix = Fix {
        id,
        album: text("Disco"),
        ..Fix::default()
    };
    lab.db.fix_tracks(&[fix]).unwrap();
    let place = tempfile::tempdir().unwrap();
    let room = place.path().join("guardando");
    let stage = |lab: &Lab, restore| {
        let job = lab.db.job(id).unwrap().unwrap();
        saver::stage(job, restore, lab.covers.path(), Some(&room))
    };
    let cut = |lab: &Lab| saver::cut_short(&room, |id| lab.db.job(id).unwrap()).unwrap();
    assert!(cut(&lab).is_empty());

    // Sin llegar a escribir: no queda nada.
    stage(&lab, false).unwrap().give_up();
    assert!(names(&room).is_empty());
    drop(stage(&lab, false).unwrap());
    assert!(cut(&lab).is_empty());
    assert!(names(&room).is_empty());

    // La app se cierra con la canción a medias.
    let staged = stage(&lab, false).unwrap();
    let new = fs::read(staged.fresh()).unwrap();
    fs::write(&path, &new[..new.len() / 3]).unwrap();
    staged.give_up();
    assert_eq!(cut(&lab), [id]);
    lab.scan();
    assert_eq!(lab.all()[0].album, "Disco");
    let staged = stage(&lab, false).unwrap();
    // Sale del original, no de lo que quedó a medias.
    let read = tags::read_as(staged.fresh(), &path);
    assert_eq!((read.tags.title.as_str(), read.readable), ("Uno", true));
    fs::copy(staged.fresh(), &path).unwrap();
    lab.db.settle(&staged).unwrap();
    // Y también si se cierra justo después de apuntarlo.
    drop(staged);
    assert!(cut(&lab).is_empty());
    assert!(names(&room).is_empty());
    let t = lab.all().remove(0);
    assert_eq!((t.title.as_str(), t.album.as_str()), ("Uno", "Disco"));

    // Lo mismo al deshacer.
    let staged = stage(&lab, true).unwrap();
    fs::write(&path, b"medio").unwrap();
    drop(staged);
    assert_eq!(cut(&lab), [id]);
    let staged = stage(&lab, true).unwrap();
    fs::copy(staged.fresh(), &path).unwrap();
    lab.db.settle(&staged).unwrap();
    staged.finish();
    assert!(fs::read(&path).unwrap() == first);
    assert!(names(&room).is_empty());
    assert_eq!(lab.db.saved().unwrap(), []);
}

/// Un MP3 en silencio con etiquetas de las dos clases y una que solo entiende otro programa.
#[test]
fn en_un_mp3_no_se_pierde_nada() {
    let mut lab = Lab::new();
    let path = lab.at("a.mp3");
    let mut frame = vec![0u8; 417];
    frame[..4].copy_from_slice(&[0xff, 0xfb, 0x90, 0x00]);
    fs::write(&path, frame.repeat(60)).unwrap();
    let mut old = Id3v2Tag::new();
    old.set_title("Trueno".into());
    old.set_artist("AC/DC".into());
    let own = PrivateFrame::new("programa", b"suyo".to_vec());
    old.insert(Frame::Private(own));
    let mut v23 = WriteOptions::new();
    v23.use_id3v23(true);
    old.save_to_path(&path, v23).unwrap();
    let mut end = Tag::new(TagType::Id3v1);
    end.set_title("Trueno".into());
    end.save_to_path(&path, WriteOptions::new()).unwrap();
    let first = fs::read(&path).unwrap();
    assert_eq!(first[3], 3);

    lab.scan();
    let id = lab.all()[0].id;
    let fix = Fix {
        id,
        title: text("Relámpago"),
        year: Some(1990),
        track_no: Some(4),
        ..Fix::default()
    };
    lab.db.fix_tracks(&[fix]).unwrap();
    save(&mut lab, id, false).unwrap();
    let mut file = fs::File::open(&path).unwrap();
    let song = MpegFile::read_from(&mut file, ParseOptions::new()).unwrap();
    let tag = song.id3v2().unwrap();
    assert_eq!(tag.original_version(), Id3v2Version::V3);
    assert_eq!(tag.artist().as_deref(), Some("AC/DC"));
    assert_eq!(tag.track(), Some(4));
    assert!(
        tag.into_iter()
            .any(|f| matches!(f, Frame::Private(p) if &*p.private_data == b"suyo"))
    );
    assert_eq!(song.id3v1().unwrap().title.as_deref(), Some("Relámpago"));
    assert_eq!(tags::read(&path).tags.year, Some(1990));
    save(&mut lab, id, true).unwrap();
    assert!(fs::read(&path).unwrap() == first);
}

/// `MUESTRAS=<carpeta>`: cada formato, de ida y vuelta. Deja en `<carpeta>/con` las cambiadas.
#[test]
fn formatos_de_verdad() {
    let Ok(from) = env::var("MUESTRAS") else {
        return;
    };
    let mut lab = Lab::new();
    for file in fs::read_dir(&from).unwrap().flatten() {
        if file.path().is_file() {
            fs::copy(file.path(), lab.at(file.file_name().to_str().unwrap())).unwrap();
        }
    }
    lab.scan();
    let cover = Artwork::new(lab.covers.path()).unwrap().store(&picture());
    let out = Path::new(&from).join("con");
    fs::create_dir_all(&out).unwrap();
    for t in lab.all() {
        let path = Path::new(&t.path).to_owned();
        let name = path.file_name().unwrap().to_str().unwrap().to_owned();
        let first = fs::read(&path).unwrap();
        lab.db
            .fix_tracks(&[Fix {
                id: t.id,
                title: text("Canción/Ñ 東京"),
                artist: text("Un artista"),
                album: text("Un álbum"),
                album_artist: text("Varios"),
                genre: text("Rock"),
                year: Some(1999),
                track_no: Some(7),
                disc_no: Some(2),
                cover: cover.clone(),
            }])
            .unwrap();
        let done = save(&mut lab, t.id, false);
        println!(
            "{name:24} {done:?} {} -> {}",
            first.len(),
            fs::metadata(&path).unwrap().len()
        );
        if done.is_err() {
            assert!(fs::read(&path).unwrap() == first);
            continue;
        }
        let patch = lab.db.job(t.id).unwrap().unwrap().undo.unwrap().patch.len();
        println!("{:24} para volver: {patch}", "");
        fs::copy(&path, out.join(&name)).unwrap();
        save(&mut lab, t.id, true).unwrap();
        assert!(fs::read(&path).unwrap() == first, "{name}");
    }
}

#[test]
fn se_elige_que_buscar() {
    let mut lab = Lab::new();
    for (i, (album, artist)) in [("Disco", "Uno"), ("Disco", "Uno"), ("", "Uno"), ("", "Dos")]
        .iter()
        .enumerate()
    {
        let path = lab.at(&format!("{}/{i}.wav", i % 2));
        wav(&path, i as u32);
        tag(&path, &format!("T{i}"), artist, album, |t| {
            t.insert_text(ItemKey::AlbumArtist, "Uno".into());
        });
    }
    lab.scan();
    let ids: Vec<_> = lab.all().iter().map(|t| t.id).collect();
    // A la primera no le falta nada.
    lab.db
        .fix_tracks(&[Fix {
            id: ids[0],
            genre: text("Rock"),
            year: Some(1),
            track_no: Some(1),
            cover: Artwork::new(lab.covers.path()).unwrap().store(&picture()),
            ..Fix::default()
        }])
        .unwrap();
    let get = |by, lacking| {
        let all = lab.db.choices(by, lacking).unwrap();
        let list = all.into_iter().map(|c| (c.name, c.ids));
        list.collect::<Vec<_>>()
    };
    let sorted = |some: &[usize]| {
        let mut out: Vec<_> = some.iter().map(|i| ids[*i]).collect();
        out.sort_unstable();
        out
    };
    assert_eq!(get(By::Song, false).len(), 4);
    assert_eq!(get(By::Song, true)[0], ("T1".into(), vec![ids[1]]));
    assert_eq!(get(By::Song, true).len(), 3);
    // El álbum va entero aunque solo le falte a una.
    assert_eq!(get(By::Album, true), [("Disco".into(), sorted(&[0, 1]))]);
    assert_eq!(
        get(By::Artist, true),
        [
            ("Dos".into(), vec![ids[3]]),
            ("Uno".into(), sorted(&[1, 2]))
        ]
    );
    assert_eq!(get(By::Artist, false)[1].1, sorted(&[0, 1, 2]));
    let folders = get(By::Folder, true);
    assert_eq!(
        [&folders[0].1, &folders[1].1],
        [&vec![ids[2]], &sorted(&[1, 3])]
    );

    let mut groups = lab.db.groups(&ids).unwrap();
    assert_eq!(groups.remove(0), [ids[1], ids[0]]);
    groups.sort();
    assert_eq!(groups, [[sorted(&[2, 3])[0]], [sorted(&[2, 3])[1]]]);
    assert_eq!(lab.db.groups(&[ids[1]]).unwrap(), [[ids[1]]]);
}
