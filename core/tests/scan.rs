//! Escaneo de principio a fin sobre archivos reales creados al vuelo.

use std::{
    fs,
    path::{Path, PathBuf},
    time::Instant,
};

use lofty::{
    picture::{MimeType, Picture, PictureType},
    tag::{Accessor, ItemKey},
};
use reproductor_core::{
    artwork::Cover,
    db::{Db, Filter, Fix, Sort},
    scanner::{self, Source, Summary},
};

mod lab;
use lab::*;

#[test]
fn lee_etiquetas_caratula_y_tildes() {
    let mut lab = Lab::new();
    let path = lab.at("Ñandú/canción.wav");
    wav(&path, 0);
    tag(&path, "Canción", "Señor Ñ", "Álbum", |t| {
        t.set_track(3);
        t.insert_text(ItemKey::AlbumArtist, "Varios".into());
        t.push_picture(
            Picture::unchecked(picture())
                .pic_type(PictureType::CoverFront)
                .mime_type(MimeType::Png)
                .build(),
        );
    });
    assert_eq!(
        lab.scan(),
        Summary {
            added: 1,
            ..Summary::default()
        }
    );
    let t = &lab.all()[0];
    assert_eq!(
        (t.title.as_str(), t.artist.as_str(), t.album.as_str()),
        ("Canción", "Señor Ñ", "Álbum")
    );
    assert_eq!((t.album_artist.as_str(), t.track_no), ("Varios", Some(3)));
    assert!((990..=1010).contains(&t.duration_ms), "{}", t.duration_ms);
    assert!(t.cover.is_some() && t.color.is_some());
}

#[test]
fn reescanear_no_duplica_y_detecta_cambios() {
    let mut lab = Lab::new();
    let (a, b) = (lab.at("a.wav"), lab.at("b.wav"));
    wav(&a, 1);
    wav(&b, 2);
    assert_eq!(lab.scan().added, 2);
    assert_eq!(lab.scan(), Summary::default());

    let id = lab.all()[0].id;
    lab.db.set_liked(id, true).unwrap();
    tag(&a, "Nuevo título", "X", "", |_| ());
    assert_eq!(
        lab.scan(),
        Summary {
            updated: 1,
            ..Summary::default()
        }
    );
    let changed = lab.all().into_iter().find(|t| t.id == id).unwrap();
    assert_eq!(
        (changed.title.as_str(), changed.liked),
        ("Nuevo título", true)
    );
}

#[test]
fn mover_un_archivo_conserva_el_favorito() {
    let mut lab = Lab::new();
    let old = lab.at("a.wav");
    wav(&old, 1);
    lab.scan();
    let id = lab.all()[0].id;
    lab.db.set_liked(id, true).unwrap();

    let new = lab.at("otra/b.wav");
    fs::create_dir_all(new.parent().unwrap()).unwrap();
    fs::rename(&old, &new).unwrap();
    assert_eq!(
        lab.scan(),
        Summary {
            moved: 1,
            ..Summary::default()
        }
    );
    let t = &lab.all()[0];
    assert_eq!(
        (t.id, t.liked, Path::new(&t.path)),
        (id, true, new.as_path())
    );
}

/// Algunos programas copian y borran, y la copia lleva otra fecha.
#[test]
fn mover_cambiando_la_fecha_tambien() {
    let mut lab = Lab::new();
    let old = lab.at("a.wav");
    wav(&old, 1);
    wav(&lab.at("c.wav"), 1);
    lab.scan();
    let id = |lab: &Lab, name: &str| {
        lab.all()
            .iter()
            .find(|t| t.path.ends_with(name))
            .unwrap()
            .id
    };
    let (a, c) = (id(&lab, "a.wav"), id(&lab, "c.wav"));
    lab.db.set_liked(a, true).unwrap();
    let list = lab.db.create_playlist("L").unwrap();
    lab.db.add_to_playlist(list, &[a]).unwrap();
    // Con el título corregido en la app se compara el del archivo.
    let fix = Fix {
        id: a,
        title: Some("Otro".into()),
        ..Fix::default()
    };
    lab.db.fix_tracks(&[fix]).unwrap();

    fs::create_dir_all(lab.at("otra")).unwrap();
    let away = |lab: &Lab, from: &str, to: &str| {
        fs::write(lab.at(to), fs::read(lab.at(from)).unwrap()).unwrap();
        let later = std::time::SystemTime::now() + std::time::Duration::from_secs(60);
        fs::File::options()
            .write(true)
            .open(lab.at(to))
            .unwrap()
            .set_modified(later)
            .unwrap();
        fs::remove_file(lab.at(from)).unwrap();
    };
    // Las dos miden lo mismo: las distingue su nombre.
    away(&lab, "a.wav", "otra/a.wav");
    away(&lab, "c.wav", "otra/c.wav");
    let moved = Summary {
        moved: 2,
        ..Summary::default()
    };
    assert_eq!(lab.scan(), moved);
    assert_eq!((id(&lab, "a.wav"), id(&lab, "c.wav")), (a, c));
    let now = &lab.db.tracks_by_id(&[a]).unwrap()[0];
    assert_eq!((now.liked, now.title.as_str()), (true, "Otro"));
    assert_eq!(lab.db.count(&Filter::Playlist(list)).unwrap(), 1);

    // Con otro nombre y sin título propio no hay forma de saber cuál era.
    away(&lab, "otra/a.wav", "x.wav");
    let scanned = lab.scan();
    assert_eq!((scanned.moved, scanned.added, scanned.missing), (0, 1, 1));
}

#[test]
fn tirarla_la_quita_y_vuelve_si_se_recupera() {
    let mut lab = Lab::new();
    let song = lab.at("a.wav");
    wav(&song, 1);
    lab.scan();
    let id = lab.all()[0].id;
    lab.db.set_liked(id, true).unwrap();
    let bin = lab.at("a.papelera");
    fs::rename(&song, &bin).unwrap();
    lab.db.hide(id).unwrap();
    assert!(lab.all().is_empty());
    assert_eq!(lab.scan(), Summary::default());
    fs::rename(&bin, &song).unwrap();
    lab.scan();
    assert_eq!((lab.all()[0].id, lab.all()[0].liked), (id, true));
}

#[cfg(windows)]
#[test]
fn la_misma_carpeta_con_otras_barras_no_duplica() {
    let mut lab = Lab::new();
    wav(&lab.at("musica/a.wav"), 1);
    let with =
        |sep: &str| PathBuf::from(lab.at("musica").to_str().unwrap().replace(['/', '\\'], sep));
    let (slash, back) = (with("/"), with("\\"));
    let both = [slash.clone(), back];
    let first = scanner::scan(
        &mut lab.db,
        &Source::Folders(both.to_vec()),
        lab.covers.path(),
        |_| true,
    )
    .unwrap();
    assert_eq!(first.added, 1);
    let again = scanner::scan(
        &mut lab.db,
        &Source::Folders(vec![slash]),
        lab.covers.path(),
        |_| true,
    )
    .unwrap();
    assert_eq!(again, Summary::default());
    assert_eq!(lab.all().len(), 1);
}

#[test]
fn borrar_oculta_y_volver_recupera() {
    let mut lab = Lab::new();
    let path = lab.at("a.wav");
    wav(&path, 1);
    lab.scan();
    let id = lab.all()[0].id;
    lab.db.set_liked(id, true).unwrap();

    let away = lab.covers.path().join("guardado.wav");
    fs::rename(&path, &away).unwrap();
    assert_eq!(
        lab.scan(),
        Summary {
            missing: 1,
            ..Summary::default()
        }
    );
    assert!(lab.all().is_empty() && lab.db.search("a", 5).unwrap().is_empty());

    fs::rename(&away, &path).unwrap();
    assert_eq!(lab.scan(), Summary::default());
    assert_eq!((lab.all()[0].id, lab.all()[0].liked), (id, true));
}

#[test]
fn una_carpeta_desconectada_no_borra_nada() {
    let mut lab = Lab::new();
    wav(&lab.at("usb/a.wav"), 1);
    let usb = Source::Folders(vec![lab.at("usb")]);
    scanner::scan(&mut lab.db, &usb, lab.covers.path(), |_| true).unwrap();
    fs::rename(lab.at("usb"), lab.at("quitado")).unwrap();
    let summary = scanner::scan(&mut lab.db, &usb, lab.covers.path(), |_| true).unwrap();
    assert_eq!(summary, Summary::default());
    assert_eq!(lab.all().len(), 1);
}

#[test]
fn los_danados_entran_con_su_nombre() {
    let mut lab = Lab::new();
    fs::write(lab.at("01 - Alguien - Rota.mp3"), b"esto no es un mp3").unwrap();
    fs::write(lab.at("vacia.flac"), b"").unwrap();
    fs::write(lab.at("notas.txt"), b"nada").unwrap();
    let summary = lab.scan();
    assert_eq!((summary.added, summary.unreadable), (2, 2));
    assert!(
        lab.all()
            .iter()
            .any(|t| t.title == "Rota" && t.artist == "Alguien")
    );
}

#[test]
fn carpetas_anidadas_y_ocultas() {
    let mut lab = Lab::new();
    wav(&lab.at("disco/a.wav"), 1);
    wav(&lab.at(".oculta/b.wav"), 2);
    let roots = Source::Folders(vec![lab.at(""), lab.at("disco")]);
    let summary = scanner::scan(&mut lab.db, &roots, lab.covers.path(), |_| true).unwrap();
    assert_eq!(summary.added, 1);
}

#[test]
fn usa_la_caratula_de_la_carpeta() {
    let mut lab = Lab::new();
    wav(&lab.at("disco/a.wav"), 1);
    fs::write(lab.at("disco/Folder.png"), picture()).unwrap();
    lab.scan();
    assert!(lab.all()[0].cover.is_some());
}

#[test]
fn elige_la_letra_con_tiempos() {
    let mut lab = Lab::new();
    let path = lab.at("a.wav");
    wav(&path, 1);
    tag(&path, "A", "", "", |t| {
        t.insert_text(ItemKey::UnsyncLyrics, "Sin tiempos".into());
    });
    lab.scan();
    let id = lab.all()[0].id;
    let get = |lab: &Lab| {
        scanner::lyrics_for(&lab.db, id, &path, None)
            .unwrap()
            .unwrap()
    };
    assert!(!get(&lab).synced);
    fs::write(path.with_extension("lrc"), "[00:01.00]Con tiempos").unwrap();
    assert!(get(&lab).synced);
    // En Android el archivo lo lee el sistema y manda sobre la ruta.
    let given = Some(b"[00:02.00]Dada".to_vec());
    let found = scanner::lyrics_for(&lab.db, id, &path, given)
        .unwrap()
        .unwrap();
    assert_eq!(found.lines[0].text, "Dada");
}

#[test]
fn lo_que_no_llega_al_archivo_sigue_en_la_app() {
    let mut lab = Lab::new();
    let path = lab.at("a.wav");
    wav(&path, 1);
    tag(&path, "Título", "", "", |_| {});
    let other = lab.at("b.wav");
    wav(&other, 2);
    tag(&other, "Otra", "", "", |_| {});
    lab.scan();
    let before = lab.all();
    let id = before.iter().find(|t| t.title == "Título").unwrap().id;
    let bytes = fs::read(&path).unwrap();
    let get = |lab: &Lab| lab.all().into_iter().find(|t| t.id == id).unwrap();

    let fix = |change: Fix| Fix { id, ..change };
    let first = fix(Fix {
        artist: Some("Ñandú".into()),
        year: Some(1999),
        cover: Some(Cover {
            name: "abc".into(),
            color: 5,
        }),
        ..Fix::default()
    });
    lab.db.fix_tracks(&[first]).unwrap();
    // Un segundo arreglo suma, no borra el primero.
    let second = fix(Fix {
        album: Some("Disco".into()),
        ..Fix::default()
    });
    lab.db.fix_tracks(&[second]).unwrap();
    let t = get(&lab);
    assert_eq!(
        (
            t.title.as_str(),
            t.artist.as_str(),
            t.album.as_str(),
            t.year
        ),
        ("Título", "Ñandú", "Disco", Some(1999))
    );
    assert_eq!((t.cover.as_deref(), t.color), (Some("abc"), Some(5)));
    assert_eq!(lab.db.search("nandu", 9).unwrap().len(), 1);
    assert_eq!(lab.db.unsaved().unwrap(), [id]);
    assert_eq!(fs::read(&path).unwrap(), bytes);

    // Si el archivo cambia, lo completado sigue encima y lo demás se actualiza.
    tag(&path, "Título nuevo", "Del archivo", "", |_| {});
    lab.scan();
    let t = get(&lab);
    assert_eq!(
        (t.title.as_str(), t.artist.as_str()),
        ("Título nuevo", "Ñandú")
    );

    // Deshacer también vale para las que no tienen nada.
    let ids: Vec<_> = before.iter().map(|t| t.id).collect();
    lab.db.undo_fixes(&ids).unwrap();
    let t = get(&lab);
    assert_eq!(
        (
            t.title.as_str(),
            t.artist.as_str(),
            t.album.as_str(),
            t.year
        ),
        ("Título nuevo", "Del archivo", "", None)
    );
    assert_eq!((t.cover, t.color), (None, None));
    assert_eq!(lab.db.search("nandu", 9).unwrap(), []);
    assert_eq!(lab.db.unsaved().unwrap(), []);
    assert_eq!(lab.all().len(), 2);
}

#[test]
fn lo_encontrado_se_guarda_hasta_revisarlo() {
    let mut lab = Lab::new();
    for i in 0..2 {
        wav(&lab.at(&format!("{i}.wav")), i);
    }
    lab.scan();
    let disc: Vec<_> = lab.all().iter().map(|t| t.id).collect();
    lab.db.save_lookup(&disc, 100, Some("algo")).unwrap();
    assert_eq!(lab.db.lookups().unwrap(), ["algo"]);
    lab.db.save_lookup(&disc, 100, None).unwrap();
    assert!(lab.db.lookups().unwrap().is_empty());
}

#[test]
fn la_letra_de_internet_no_pisa_la_del_usuario() {
    let mut lab = Lab::new();
    let path = lab.at("a.wav");
    wav(&path, 1);
    tag(&path, "A", "", "", |_| {});
    lab.scan();
    let id = lab.all()[0].id;
    let get = |lab: &Lab| scanner::lyrics_for(&lab.db, id, &path, None).unwrap();
    assert!(lab.db.online_lyrics_due(id, 0).unwrap());

    // Buscada y sin resultado: se recuerda hasta la fecha.
    lab.db.set_online_lyrics(id, None, 1000).unwrap();
    assert!(get(&lab).is_none());
    assert!(!lab.db.online_lyrics_due(id, 999).unwrap());
    assert!(lab.db.online_lyrics_due(id, 1000).unwrap());

    let timed = Some("[00:03.00]De fuera");
    lab.db.set_online_lyrics(id, timed, 0).unwrap();
    assert!(get(&lab).is_some_and(|l| l.online && l.synced));

    // Una suya sin tiempos cede ante la de fuera solo si esta los tiene.
    fs::write(path.with_extension("txt"), "Mía").unwrap();
    assert!(get(&lab).is_some_and(|l| l.online));
    lab.db.set_online_lyrics(id, Some("De fuera"), 0).unwrap();
    assert_eq!(get(&lab).unwrap().lines[0].text, "Mía");
    lab.db.set_online_lyrics(id, timed, 0).unwrap();
    fs::write(path.with_extension("lrc"), "[00:01.00]Mía").unwrap();
    assert!(get(&lab).is_some_and(|l| !l.online && l.synced));

    // La escrita en la app manda sobre todas, tenga tiempos o no, y al quitarla vuelven.
    lab.db.set_own_lyrics(id, Some("Escrita")).unwrap();
    assert!(get(&lab).is_some_and(|l| l.own && !l.synced && l.lines[0].text == "Escrita"));
    lab.db
        .set_own_lyrics(id, Some("[00:02.00]Corregida"))
        .unwrap();
    let (found, text) = scanner::lyrics_and_text(&lab.db, id, &path, None)
        .unwrap()
        .unwrap();
    assert!(found.own && found.synced);
    assert_eq!(text, "[00:02.00]Corregida");
    lab.scan();
    assert!(get(&lab).unwrap().own);
    lab.db.set_own_lyrics(id, None).unwrap();
    assert!(get(&lab).is_some_and(|l| !l.own && l.lines[0].text == "Mía"));

    // Reescanear no la pierde.
    fs::remove_file(path.with_extension("lrc")).unwrap();
    tag(&path, "Otro título", "", "", |_| {});
    lab.scan();
    assert!(get(&lab).is_some_and(|l| l.online));
}

#[test]
fn se_puede_parar() {
    let mut lab = Lab::new();
    for i in 0..450 {
        wav(&lab.at(&format!("{i}.wav")), i);
    }
    let roots = Source::Folders(vec![lab.music.path().to_owned()]);
    let summary = scanner::scan(&mut lab.db, &roots, lab.covers.path(), |p| p.done < 200).unwrap();
    assert!(summary.cancelled);
    assert_eq!(summary.added, 200);
    assert_eq!(lab.scan().added, 250);
}

/// Los objetivos del plan. Se lanza aparte: `cargo test --release -- --ignored --nocapture`.
#[test]
#[ignore = "mide tiempos"]
fn diez_mil_canciones() {
    let mut lab = Lab::new();
    for i in 0..10_000u32 {
        wav(
            &lab.at(&format!("artista {}/tema {i}.wav", i % 300)),
            i % 500,
        );
    }
    let start = Instant::now();
    assert_eq!(lab.scan().added, 10_000);
    println!("primer escaneo: {:?}", start.elapsed());

    let start = Instant::now();
    assert_eq!(lab.scan(), Summary::default());
    let rescan = start.elapsed();
    println!("reescaneo: {rescan:?}");

    let mut worst = std::time::Duration::ZERO;
    for text in ["t", "te", "tema", "tema 99", "tema 1234", "zzz"] {
        let start = Instant::now();
        lab.db.search(text, 50).unwrap();
        println!("buscar «{text}»: {:?}", start.elapsed());
        worst = worst.max(start.elapsed());
    }
    for (name, run) in [
        (
            "álbumes",
            (|db: &Db| db.albums().unwrap().len()) as fn(&Db) -> usize,
        ),
        ("artistas", |db| db.artists().unwrap().len()),
        ("carpetas", |db| db.folders().unwrap().len()),
        ("200 canciones", |db| {
            db.tracks(&Filter::All, Sort::Title, 5000, 200)
                .unwrap()
                .len()
        }),
    ] {
        let start = Instant::now();
        let n = run(&lab.db);
        println!("{name} ({n}): {:?}", start.elapsed());
    }
    assert!(rescan.as_secs_f32() < 3.0);
    assert!(worst.as_millis() < 50);
}

#[test]
fn quitar_una_carpeta_oculta_y_volver_a_ponerla_recupera() {
    let mut lab = Lab::new();
    wav(&lab.at("uno/a.wav"), 1);
    wav(&lab.at("dos/b.wav"), 2);
    let mut scan = |names: &[&str]| {
        let roots = Source::Folders(names.iter().map(|n| lab.music.path().join(n)).collect());
        scanner::scan(&mut lab.db, &roots, lab.covers.path(), |_| true).unwrap()
    };
    assert_eq!(scan(&["uno", "dos"]).added, 2);
    assert_eq!(scan(&["uno"]).missing, 1);
    assert_eq!(scan(&["uno", "dos"]), Summary::default());
    assert_eq!(lab.all().len(), 2);
}

#[test]
fn escanea_la_lista_del_sistema() {
    let mut lab = Lab::new();
    let files: Vec<_> = (0..3).map(|i| lab.at(&format!("c{i}/x{i}.wav"))).collect();
    for (i, f) in files.iter().enumerate() {
        wav(f, i as u32);
    }
    let mut scan = |files: &[PathBuf]| {
        let list = Source::Files(files.to_vec());
        scanner::scan(&mut lab.db, &list, lab.covers.path(), |_| true).unwrap()
    };
    assert_eq!(scan(&files).added, 3);
    assert_eq!(scan(&files[..2]).missing, 1);
    // Sin permiso, el sistema da una lista vacía: no se toca nada.
    assert_eq!(scan(&[]), Summary::default());
    // La lista puede ir por detrás de lo que hay en el disco.
    fs::remove_file(&files[0]).unwrap();
    assert_eq!(scan(&files[..2]).missing, 1);
}

#[test]
fn agrupa_por_album_artista_y_carpeta() {
    let mut lab = Lab::new();
    let song = |file: &str, title: &str, artist: &str, album: &str, by: &str| {
        let path = lab.at(file);
        wav(&path, title.len() as u32 + file.len() as u32 * 7);
        tag(&path, title, artist, album, |t| {
            if !by.is_empty() {
                t.insert_text(ItemKey::AlbumArtist, by.into());
            }
        });
    };
    song("mix/1.wav", "Uno", "Ana", "Éxitos", "Varios");
    song("mix/2.wav", "Dos", "Ángel", "Éxitos", "Varios");
    song("ana/1.wav", "Tres", "Ana", "Éxitos", "");
    song("ana/2.wav", "Cuatro", "ANA", "Éxitos", "");
    song("suelta.wav", "Cinco", "Ñu", "", "");
    lab.scan();

    let albums = lab.db.albums().unwrap();
    let seen: Vec<_> = albums
        .iter()
        .map(|a| (a.artist.as_str(), a.tracks))
        .collect();
    assert_eq!(albums.len(), 2, "{albums:?}");
    assert!(seen.contains(&("Varios", 2)), "{seen:?}");

    let artists = lab.db.artists().unwrap();
    let seen: Vec<_> = artists.iter().map(|a| (a.tracks, a.albums)).collect();
    assert_eq!(seen, [(3, 2), (1, 1), (1, 0)], "{artists:?}");
    let by_ana = Filter::Artist("ana".into());
    assert_eq!(lab.db.count(&by_ana).unwrap(), 3);

    let folders = lab.db.folders().unwrap();
    assert_eq!(folders.iter().map(|f| f.tracks).sum::<u32>(), 5);
    for f in &folders {
        let inside = Filter::Folder(f.path.clone());
        assert_eq!(lab.db.count(&inside).unwrap(), f.tracks, "{}", f.path);
    }
    for a in &albums {
        let inside = lab
            .db
            .tracks(&Filter::Album(a.key.clone()), Sort::Album, 0, 9);
        assert_eq!(inside.unwrap().len(), 2);
    }
    let id = lab.all()[0].id;
    lab.db.set_liked(id, true).unwrap();
    assert_eq!(lab.db.count(&Filter::Liked).unwrap(), 1);
}

#[test]
fn una_carpeta_oculta_no_se_ve_y_vuelve_entera() {
    let mut lab = Lab::new();
    for (i, name) in [
        "Música/a.wav",
        "Audios/b.wav",
        "Audios/Enviados/c.wav",
        "Audios 2/d.wav",
    ]
    .iter()
    .enumerate()
    {
        wav(&lab.at(name), i as u32);
    }
    lab.scan();
    let folder = |lab: &Lab, end: &str| {
        let all = lab.db.folders().unwrap();
        all.into_iter()
            .find(|f| Path::new(&f.path).ends_with(end))
            .unwrap()
            .path
    };
    let audios = folder(&lab, "Audios");
    let ids = |lab: &Lab| lab.all().iter().map(|t| t.id).collect::<Vec<_>>();
    let before = ids(&lab);
    let list = lab.db.create_playlist("Mía").unwrap();
    lab.db.add_to_playlist(list, &before).unwrap();

    // La de fuera hace innecesaria la de dentro, en cualquier orden.
    let sent = folder(&lab, "Enviados");
    assert_eq!(lab.db.hide_folder(&sent).unwrap().len(), 1);
    assert_eq!(lab.db.hide_folder(&audios).unwrap().len(), 1);
    lab.db.hide_folder(&sent).unwrap();
    assert_eq!(lab.db.hidden().unwrap(), [audios.as_str()]);
    lab.db.show_folder(&audios).unwrap();
    lab.scan();
    assert_eq!(ids(&lab), before);

    // La carpeta de al lado, que empieza igual, se queda.
    let gone = lab.db.hide_folder(&audios).unwrap();
    assert_eq!(gone.len(), 2);
    assert_eq!(lab.all().len(), 2);
    assert_eq!(lab.db.count(&Filter::Playlist(list)).unwrap(), 2);
    assert_eq!(lab.db.hidden().unwrap(), [audios.as_str()]);
    assert!(lab.db.hide_folder(&audios).unwrap().is_empty());

    // Tampoco entra lo que llegue después, ni con la lista del sistema.
    wav(&lab.at("Audios/nuevo.wav"), 9);
    assert_eq!(lab.scan(), Summary::default());
    let files = ["Música/a.wav", "Audios/nuevo.wav", "Audios 2/d.wav"].map(|n| lab.at(n));
    let system = Source::Files(files.to_vec());
    scanner::scan(&mut lab.db, &system, lab.covers.path(), |_| true).unwrap();
    assert_eq!(lab.all().len(), 2);

    lab.db.show_folder(&audios).unwrap();
    assert_eq!(lab.scan().added, 1);
    assert_eq!(lab.db.count(&Filter::Playlist(list)).unwrap(), 4);
    assert!(before.iter().all(|id| ids(&lab).contains(id)));
}

#[test]
fn ocultarla_mientras_se_lee_tambien_vale() {
    let mut lab = Lab::new();
    wav(&lab.at("Audios/a.wav"), 1);
    lab.scan();
    let audios = lab.db.folders().unwrap()[0].path.clone();
    let file = lab.covers.path().join("b.db");
    let mut db = Db::open(&file).unwrap();
    let other = Db::open(&file).unwrap();
    let roots = Source::Folders(vec![lab.music.path().to_owned()]);
    let mut first = true;
    scanner::scan(&mut db, &roots, lab.covers.path(), |_| {
        if std::mem::take(&mut first) {
            other.hide_folder(&audios).unwrap();
        }
        true
    })
    .unwrap();
    assert_eq!(db.count(&Filter::All).unwrap(), 0);
}
