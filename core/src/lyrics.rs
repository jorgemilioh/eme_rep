//! Lector de letras: LRC normal, LRC por palabra (`<mm:ss.xx>`) y texto sin tiempos.

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct Lyrics {
    /// `false` si el texto no trae tiempos: se muestra entero, sin resaltar.
    pub synced: bool,
    pub lines: Vec<Line>,
    /// Traída de Internet, y no del usuario.
    pub online: bool,
    /// Escrita por el usuario en la app.
    pub own: bool,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Line {
    pub start_ms: u32,
    pub text: String,
    /// Vacío si la línea no trae tiempos por palabra.
    pub words: Vec<Word>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Word {
    pub start_ms: u32,
    /// Conserva los espacios: unir todas las palabras da el texto de la línea.
    pub text: String,
}

/// Una letra ocupa unos pocos kB. Lo que pase de aquí no lo es, o está hecho para bloquear la app.
pub const MAX_BYTES: usize = 256 * 1024;
/// Líneas y palabras en total: una línea con muchos tiempos repite todas sus palabras.
const MAX_PARTS: usize = 50_000;

/// Sin líneas si no hay letra o si es desmesurada.
pub fn parse(source: &str) -> Lyrics {
    if source.len() > MAX_BYTES {
        return Lyrics::default();
    }
    let source = source.trim_start_matches('\u{feff}');
    let offset = source.lines().find_map(offset_tag).unwrap_or(0);

    let mut lines = Vec::new();
    let mut parts = 0;
    for raw in source.lines() {
        let (stamps, body) = leading_stamps(raw.trim());
        if stamps.is_empty() {
            continue;
        }
        let (text, words) = split_words(body);
        parts += stamps.len() * (1 + words.len());
        if parts > MAX_PARTS {
            return Lyrics::default();
        }
        let first = i64::from(stamps[0]);
        for &stamp in &stamps {
            // Una línea repetida lleva las palabras desplazadas a cada repetición.
            let words = words
                .iter()
                .map(|w| Word {
                    start_ms: shift(i64::from(w.start_ms) + i64::from(stamp) - first, offset),
                    text: w.text.clone(),
                })
                .collect();
            lines.push(Line {
                start_ms: shift(stamp.into(), offset),
                text: text.clone(),
                words,
            });
        }
    }

    if lines.is_empty() {
        return plain(source);
    }
    lines.sort_by_key(|l| l.start_ms);
    Lyrics {
        synced: true,
        lines,
        ..Lyrics::default()
    }
}

/// Decodifica un archivo de letras: UTF-8, UTF-16 con BOM o, si no, Latin-1.
pub fn decode(bytes: &[u8]) -> String {
    let utf16 = |rest: &[u8], unit: fn([u8; 2]) -> u16| {
        let units: Vec<u16> = rest.as_chunks::<2>().0.iter().map(|c| unit(*c)).collect();
        String::from_utf16_lossy(&units)
    };
    match bytes {
        [0xFF, 0xFE, rest @ ..] => utf16(rest, u16::from_le_bytes),
        [0xFE, 0xFF, rest @ ..] => utf16(rest, u16::from_be_bytes),
        _ => match std::str::from_utf8(bytes) {
            Ok(text) => text.to_owned(),
            Err(_) => bytes.iter().map(|&b| b as char).collect(),
        },
    }
}

fn plain(source: &str) -> Lyrics {
    let text = source
        .lines()
        .map(str::trim)
        .filter(|l| !is_tag(l))
        .collect::<Vec<_>>()
        .join("\n");
    let lines = match text.trim() {
        text if text.is_empty() || text.lines().count() > MAX_PARTS => Vec::new(),
        text => text
            .lines()
            .map(|l| Line {
                start_ms: 0,
                text: l.to_owned(),
                words: Vec::new(),
            })
            .collect(),
    };
    Lyrics {
        lines,
        ..Lyrics::default()
    }
}

/// `[ar:...]`, `[ti:...]` y similares; `[Estribillo]` no lo es y se conserva.
fn is_tag(line: &str) -> bool {
    const TAGS: [&str; 11] = [
        "ar", "ti", "al", "au", "by", "re", "ve", "la", "length", "offset", "tool",
    ];
    line.strip_prefix('[')
        .and_then(|l| l.strip_suffix(']'))
        .and_then(|l| l.split_once(':'))
        .is_some_and(|(key, _)| TAGS.contains(&key.trim().to_ascii_lowercase().as_str()))
}

/// `[offset:+500]`: positivo adelanta la letra.
fn offset_tag(line: &str) -> Option<i64> {
    let (key, value) = line
        .trim()
        .strip_prefix('[')?
        .strip_suffix(']')?
        .split_once(':')?;
    if !key.trim().eq_ignore_ascii_case("offset") {
        return None;
    }
    value.trim().parse().ok()
}

fn shift(ms: i64, offset: i64) -> u32 {
    ms.saturating_sub(offset).clamp(0, i64::from(u32::MAX)) as u32
}

fn leading_stamps(mut rest: &str) -> (Vec<u32>, &str) {
    let mut stamps = Vec::new();
    while let Some((stamp, after)) = take_stamp(rest, '[', ']') {
        stamps.push(stamp);
        rest = after.trim_start();
    }
    (stamps, rest)
}

fn split_words(body: &str) -> (String, Vec<Word>) {
    let mut words: Vec<Word> = Vec::new();
    let mut text = String::new();
    let mut rest = body;
    while !rest.is_empty() {
        if let Some((start_ms, after)) = take_stamp(rest, '<', '>') {
            words.push(Word {
                start_ms,
                text: String::new(),
            });
            rest = after;
            continue;
        }
        let ch = rest.chars().next().expect("rest no está vacío");
        // Sin espacio doble cuando el archivo lo pone a ambos lados de la marca.
        if !(ch == ' ' && (text.is_empty() || text.ends_with(' '))) {
            text.push(ch);
            if let Some(word) = words.last_mut() {
                word.text.push(ch);
            }
        }
        rest = &rest[ch.len_utf8()..];
    }
    // La última marca suele cerrar la línea y no lleva texto.
    words.retain(|w| !w.text.trim().is_empty());
    (text.trim_end().to_owned(), words)
}

fn take_stamp(text: &str, open: char, close: char) -> Option<(u32, &str)> {
    let rest = text.strip_prefix(open)?;
    // Un tiempo es corto: sin buscar el cierre por toda la línea en cada carácter.
    let end = rest.bytes().take(16).position(|b| b == close as u8)?;
    Some((parse_time(&rest[..end])?, &rest[end + 1..]))
}

/// `mm:ss`, `mm:ss.x`, `mm:ss.xx`, `mm:ss.xxx`, con `.` o `:` antes de la fracción.
fn parse_time(text: &str) -> Option<u32> {
    let number = |s: &str| -> Option<u32> {
        if s.is_empty() || !s.bytes().all(|b| b.is_ascii_digit()) {
            return None;
        }
        s.parse().ok()
    };
    let (minutes, rest) = text.trim().split_once(':')?;
    let (seconds, fraction) = match rest.split_once(['.', ':']) {
        Some((s, f)) => (s, Some(f)),
        None => (rest, None),
    };
    let millis = match fraction {
        None => 0,
        Some(f) if f.len() <= 3 => number(f)? * 10u32.pow(3 - f.len() as u32),
        Some(_) => return None,
    };
    number(minutes)?
        .checked_mul(60_000)?
        .checked_add(number(seconds)?.checked_mul(1000)?)?
        .checked_add(millis)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ordena_y_repite_lineas() {
        let l = parse("[ar:Alguien]\n[00:10.50]Dos\n[00:01.2][00:20]Coro\n");
        assert!(l.synced);
        let got: Vec<_> = l
            .lines
            .iter()
            .map(|l| (l.start_ms, l.text.as_str()))
            .collect();
        assert_eq!(got, [(1200, "Coro"), (10500, "Dos"), (20000, "Coro")]);
    }

    #[test]
    fn el_desfase_positivo_adelanta() {
        assert_eq!(parse("[offset:+500]\n[00:01.00]a").lines[0].start_ms, 500);
        assert_eq!(parse("[offset:-500]\n[00:01.00]a").lines[0].start_ms, 1500);
        assert_eq!(parse("[offset:5000]\n[00:01.00]a").lines[0].start_ms, 0);
    }

    #[test]
    fn lee_tiempos_por_palabra() {
        let l = parse("[00:01.00] <00:01.00> Ay <00:01.50> corazón <00:02.00>");
        let line = &l.lines[0];
        assert_eq!(line.text, "Ay corazón");
        let words: Vec<_> = line
            .words
            .iter()
            .map(|w| (w.start_ms, w.text.as_str()))
            .collect();
        assert_eq!(words, [(1000, "Ay "), (1500, "corazón ")]);
    }

    #[test]
    fn conserva_los_silencios_instrumentales() {
        let l = parse("[00:01.00]a\n[00:05.00]\n[00:09.00]b");
        assert_eq!(l.lines.len(), 3);
        assert_eq!(l.lines[1].text, "");
    }

    #[test]
    fn texto_sin_tiempos() {
        let l = parse("[ti:X]\n[Estribillo]\nHola\n\nAdiós");
        assert!(!l.synced);
        let got: Vec<_> = l.lines.iter().map(|l| l.text.as_str()).collect();
        assert_eq!(got, ["[Estribillo]", "Hola", "", "Adiós"]);
        assert!(parse("  \n ").lines.is_empty());
    }

    #[test]
    fn no_falla_con_entradas_rotas() {
        for s in [
            "[",
            "[99",
            "[aa:bb]x",
            "[00:01.1234]x",
            "<",
            "[99999999999:00]x",
            "[00:01]<",
            "[71582:47.296]x",
            "[00:01]<71582:47.295>a",
            "[71582:47.295][00:00]<00:00>a<71582:47.295>b",
            "[offset:-9223372036854775808]\n[00:01]<00:01>a",
            "[ñ:ñ]<ñ>",
        ] {
            parse(s);
        }
    }

    #[test]
    fn descarta_las_hechas_para_bloquear() {
        let start = std::time::Instant::now();
        let bombs = [
            // Cada tiempo repite todas las palabras: 64 millones con 160 kB.
            "[00:01.00]".repeat(8000) + &"<00:01.00>a".repeat(8000),
            ("[00:01.00]".repeat(100) + &"<00:01.00>a".repeat(100) + "\n").repeat(100),
            "\n".repeat(200) + &"a\n".repeat(60_000),
            "a".repeat(MAX_BYTES + 1),
        ];
        for bomb in &bombs {
            assert!(parse(bomb).lines.is_empty(), "{}", &bomb[..20]);
        }
        // Estas se leen, pero sin eternizarse.
        parse(&("[00:01.00]".to_owned() + &"<".repeat(200_000)));
        parse(&"[".repeat(200_000));
        assert!(start.elapsed().as_secs() < 5, "{:?}", start.elapsed());
    }

    #[test]
    fn una_letra_larga_de_verdad_entra() {
        // Un rap de 2000 palabras con sus tiempos, y un audiolibro de 20 horas.
        let words = ("[00:01.00]".to_owned() + &"<00:01.00>palabra ".repeat(10) + "\n").repeat(200);
        assert_eq!(parse(&words).lines.len(), 200);
        let book = "[999:01.00]Una frase\n".repeat(10_000);
        assert_eq!(parse(&book).lines.len(), 10_000);
    }

    #[test]
    fn decodifica_varias_codificaciones() {
        assert_eq!(decode("canción".as_bytes()), "canción");
        assert_eq!(decode(b"canci\xf3n"), "canción");
        assert_eq!(decode(&[0xFF, 0xFE, 0xF1, 0x00]), "ñ");
    }
}
