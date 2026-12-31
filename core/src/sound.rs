//! Huella de cómo suena una canción, la de Chromaprint: un resumen con el que AcoustID la
//! reconoce. Con ella no se puede volver a oír.

use std::{
    fs::File,
    panic,
    path::Path,
    time::{Duration, Instant},
};

use rusty_chromaprint::{Configuration, FingerprintCompressor, Fingerprinter};
use symphonia::{
    core::{
        codecs::audio::AudioDecoderOptions,
        common::Limit,
        errors::Error,
        formats::{FormatOptions, TrackType, probe::Hint},
        io::MediaSourceStream,
        meta::MetadataOptions,
    },
    default::{get_codecs, get_probe},
};

/// Lo que mira AcoustID: el principio de la canción.
const SECONDS: u64 = 120;
/// Un archivo hecho para que no se acabe nunca no la bloquea.
const PATIENCE: Duration = Duration::from_secs(40);

/// La huella, escrita como la pide AcoustID. `None` si no se puede leer ese formato, o si es
/// demasiado corta.
pub fn fingerprint(path: &Path) -> Option<String> {
    let config = Configuration::preset_test2();
    // El archivo puede estar hecho para hacer fallar al lector.
    let parts = panic::catch_unwind(|| listen(path, &config)).ok()??;
    Some(base64(
        &FingerprintCompressor::from(&config).compress(&parts),
    ))
}

fn listen(path: &Path, config: &Configuration) -> Option<Vec<u32>> {
    let started = Instant::now();
    let source = MediaSourceStream::new(Box::new(File::open(path).ok()?), Default::default());
    let mut hint = Hint::new();
    if let Some(ext) = path.extension().and_then(|e| e.to_str()) {
        hint.with_extension(ext);
    }
    // Las etiquetas y las carátulas aquí no hacen falta.
    let tags = MetadataOptions::default()
        .limit_tag_bytes(Limit::Maximum(64 * 1024))
        .limit_visual_bytes(Limit::Maximum(64 * 1024));
    let mut format = get_probe()
        .probe(&hint, source, FormatOptions::default(), tags)
        .ok()?;
    let track = format.default_track(TrackType::Audio)?;
    let id = track.id;
    let mut decoder = get_codecs()
        .make_audio_decoder(
            track.codec_params.as_ref()?.audio()?,
            &AudioDecoderOptions::default(),
        )
        .ok()?;

    let mut printer = Fingerprinter::new(config);
    let mut sound: Option<(u32, usize)> = None;
    let mut left = 0;
    let mut samples: Vec<i16> = Vec::new();
    while started.elapsed() < PATIENCE {
        let Ok(Some(packet)) = format.next_packet() else {
            break;
        };
        if packet.track_id != id {
            continue;
        }
        let decoded = match decoder.decode(&packet) {
            Ok(decoded) => decoded,
            Err(Error::DecodeError(_) | Error::IoError(_)) => continue,
            Err(_) => break,
        };
        let (rate, channels) = (decoded.spec().rate(), decoded.spec().channels().count());
        if decoded.frames() == 0 {
            continue;
        }
        // Con cifras imposibles, ajustar el sonido gastaría toda la memoria.
        if !(8000..=768_000).contains(&rate) || !(1..=32).contains(&channels) {
            return None;
        }
        match sound {
            None => {
                printer.start(rate, channels.try_into().ok()?).ok()?;
                left = SECONDS * u64::from(rate);
                sound = Some((rate, channels));
            }
            // Cambia a mitad de canción: basta con lo oído.
            Some(first) if first != (rate, channels) => break,
            Some(_) => {}
        }
        decoded.copy_to_vec_interleaved(&mut samples);
        let frames = left.min((samples.len() / channels) as u64);
        printer.consume(&samples[..frames as usize * channels]);
        left -= frames;
        if left == 0 {
            break;
        }
    }
    sound?;
    printer.finish();
    let parts = printer.fingerprint();
    // Menos de unos segundos no dice nada.
    (parts.len() >= 40).then(|| parts.to_vec())
}

/// Sin relleno, y con los signos que valen en una dirección.
fn base64(bytes: &[u8]) -> String {
    const SIGNS: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
    let mut out = String::with_capacity(bytes.len().div_ceil(3) * 4);
    for part in bytes.chunks(3) {
        let all = part
            .iter()
            .fold(0u32, |all, &b| all << 8 | u32::from(b))
            .wrapping_shl(8 * (3 - part.len() as u32));
        for i in 0..=part.len() as u32 {
            out.push(SIGNS[(all >> (18 - 6 * i) & 63) as usize].into());
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use rusty_chromaprint::match_fingerprints;

    use super::*;

    /// Un WAV con una nota distinta cada medio segundo. `quiet` baja el volumen.
    fn melody(path: &Path, seconds: u32, rate: u32, seed: u32, quiet: f32) {
        let mut data = Vec::new();
        for i in 0..seconds * rate {
            let t = i as f32 / rate as f32;
            let mix = (i / (rate / 2))
                .wrapping_mul(374_761_393)
                .wrapping_add(seed.wrapping_mul(668_265_263));
            let note = (mix ^ (mix >> 13)).wrapping_mul(1_274_126_177) >> 27;
            let hz = 220.0 * 2f32.powf(note as f32 / 12.0);
            let sample = (t * hz * std::f32::consts::TAU).sin() * 12000.0 * quiet;
            data.extend((sample as i16).to_le_bytes());
        }
        let mut wav = Vec::new();
        wav.extend(b"RIFF");
        wav.extend((36 + data.len() as u32).to_le_bytes());
        wav.extend(b"WAVEfmt \x10\0\0\0\x01\0\x01\0");
        wav.extend(rate.to_le_bytes());
        wav.extend((rate * 2).to_le_bytes());
        wav.extend(b"\x02\0\x10\0data");
        wav.extend((data.len() as u32).to_le_bytes());
        wav.extend(data);
        std::fs::write(path, wav).unwrap();
    }

    /// Los segundos en los que dos canciones suenan igual.
    fn alike(a: &Path, b: &Path) -> f32 {
        let config = Configuration::preset_test2();
        let (a, b) = (listen(a, &config).unwrap(), listen(b, &config).unwrap());
        match_fingerprints(&a, &b, &config)
            .unwrap()
            .iter()
            .filter(|s| s.score < 5.0)
            .map(|s| s.duration(&config))
            .sum()
    }

    #[test]
    fn reconoce_lo_que_suena_igual() {
        let dir = tempfile::tempdir().unwrap();
        let at = |name: &str| dir.path().join(name);
        melody(&at("a.wav"), 30, 44100, 1, 1.0);
        melody(&at("b.wav"), 30, 48000, 1, 0.4);
        melody(&at("c.wav"), 30, 44100, 77, 1.0);
        assert!(alike(&at("a.wav"), &at("b.wav")) > 20.0);
        assert!(alike(&at("a.wav"), &at("c.wav")) < 10.0);

        // Algoritmo 1, el que espera AcoustID.
        let print = fingerprint(&at("a.wav")).unwrap();
        assert!(print.starts_with("AQ"), "{print}");
        assert_eq!(fingerprint(&at("a.wav")).unwrap(), print);
    }

    #[test]
    fn solo_oye_el_principio() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("larga.wav");
        melody(&path, 130, 11025, 1, 1.0);
        let config = Configuration::preset_test2();
        let heard =
            listen(&path, &config).unwrap().len() as f32 * config.item_duration_in_seconds();
        assert!((112.0..=120.0).contains(&heard), "{heard}");
    }

    #[test]
    fn lo_que_no_es_musica_no_falla() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("a.mp3");
        std::fs::write(&path, vec![0xFF; 100_000]).unwrap();
        assert_eq!(fingerprint(&path), None);
        std::fs::write(&path, b"").unwrap();
        assert_eq!(fingerprint(&path), None);
        melody(&path, 2, 44100, 1, 1.0);
        assert_eq!(fingerprint(&path), None);
        assert_eq!(fingerprint(dir.path()), None);
        assert_eq!(fingerprint(&dir.path().join("no está.mp3")), None);
    }

    /// `HUELLA`: una carpeta con la misma música en varios formatos, y en `base.wav`.
    #[test]
    fn formatos_de_verdad() {
        let Ok(folder) = std::env::var("HUELLA") else {
            return;
        };
        let config = Configuration::preset_test2();
        let base = Path::new(&folder).join("base.wav");
        for file in std::fs::read_dir(&folder).unwrap() {
            let path = file.unwrap().path();
            let start = Instant::now();
            let heard = listen(&path, &config).is_some();
            let took = start.elapsed();
            let same = if heard { alike(&base, &path) } else { 0.0 };
            println!("{} {took:?} {same} s iguales", path.display());
            assert!(!heard || same > 100.0);
        }
    }

    #[test]
    fn se_escribe_en_base64() {
        for (from, to) in [
            (&b""[..], ""),
            (b"f", "Zg"),
            (b"fo", "Zm8"),
            (b"foo", "Zm9v"),
            (&[0xFB, 0xFF, 0xFE], "-__-"),
        ] {
            assert_eq!(base64(from), to);
        }
    }
}
