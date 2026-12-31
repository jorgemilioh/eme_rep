//! Orden de lectura humano: sin mayúsculas ni tildes, la ñ tras la n y los números por su valor.

use std::cmp::Ordering;

/// Nombre con el que SQLite conoce este orden.
pub const NAME: &str = "HUMANO";

pub fn compare(a: &str, b: &str) -> Ordering {
    let (mut a, mut b) = (a.chars().peekable(), b.chars().peekable());
    loop {
        let (Some(&x), Some(&y)) = (a.peek(), b.peek()) else {
            return a.peek().is_some().cmp(&b.peek().is_some());
        };
        let order = if x.is_ascii_digit() && y.is_ascii_digit() {
            number(&mut a).cmp(&number(&mut b))
        } else {
            a.next();
            b.next();
            weight(x).cmp(&weight(y))
        };
        if order != Ordering::Equal {
            return order;
        }
    }
}

/// Cifras sin ceros delante: con más cifras es mayor, y con las mismas decide el texto.
fn number(chars: &mut std::iter::Peekable<std::str::Chars<'_>>) -> (usize, String) {
    let mut digits = String::new();
    while let Some(c) = chars.next_if(char::is_ascii_digit) {
        if c != '0' || !digits.is_empty() {
            digits.push(c);
        }
    }
    (digits.len(), digits)
}

/// La letra base y, para la ñ, un escalón más.
fn weight(c: char) -> (char, u8) {
    let c = c.to_lowercase().next().unwrap_or(c);
    let base = match c {
        'ñ' => return ('n', 1),
        'à'..='å' | 'ā' | 'ă' | 'ą' => 'a',
        'ç' | 'ć' | 'č' => 'c',
        'ď' | 'đ' => 'd',
        'è'..='ë' | 'ē' | 'ė' | 'ę' | 'ě' => 'e',
        'ğ' => 'g',
        'ì'..='ï' | 'ī' | 'į' | 'ı' => 'i',
        'ł' => 'l',
        'ń' | 'ň' => 'n',
        'ò'..='ö' | 'ø' | 'ō' | 'ő' => 'o',
        'ř' => 'r',
        'ś' | 'ş' | 'š' | 'ș' => 's',
        'ť' | 'ț' => 't',
        'ù'..='ü' | 'ū' | 'ů' | 'ű' => 'u',
        'ý' | 'ÿ' => 'y',
        'ź' | 'ż' | 'ž' => 'z',
        other => other,
    };
    (base, 0)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ordena_como_una_persona() {
        let mut names = [
            "Zoo",
            "ñu",
            "Tema 10",
            "ángel",
            "Nube",
            "Tema 2",
            "Ana",
            "oso",
            "Anzuelo",
            "tema 02 b",
        ];
        names.sort_by(|a, b| compare(a, b));
        assert_eq!(
            names,
            [
                "Ana",
                "ángel",
                "Anzuelo",
                "Nube",
                "ñu",
                "oso",
                "Tema 2",
                "tema 02 b",
                "Tema 10",
                "Zoo"
            ]
        );
    }

    #[test]
    fn iguales_salvo_tildes_y_mayusculas() {
        assert_eq!(compare("BEYONCÉ", "beyonce"), Ordering::Equal);
        assert_ne!(compare("ano", "año"), Ordering::Equal);
        assert_eq!(compare("", ""), Ordering::Equal);
        assert_eq!(compare("", "a"), Ordering::Less);
    }
}
