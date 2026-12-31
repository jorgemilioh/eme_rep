//! Volver atrás: lo justo para rehacer, byte a byte, el archivo de antes a partir del de ahora.
//!
//! Al cambiar etiquetas el sonido no cambia, solo se mueve de sitio: basta con guardar lo demás.

use std::{
    fs::File,
    io::{self, Read, Seek, SeekFrom, Write},
    ops::Range,
};

const CHUNK: usize = 64 * 1024;
/// Trozo que se busca en el otro archivo para volver a encajarlos.
const ANCHOR: usize = 64;
/// Menos que esto se guarda tal cual.
const SMALL: u64 = 512;
const DEPTH: u32 = 32;

#[derive(Debug, PartialEq)]
enum Step {
    /// Copiar de aquí, del archivo de ahora.
    Keep(Range<u64>),
    Put(Vec<u8>),
}

#[derive(Debug, Default, PartialEq)]
pub struct Patch(Vec<Step>);

impl Patch {
    /// `None` si habría que guardar más de `most` bytes.
    pub fn make(old: &File, new: &File, most: u64) -> io::Result<Option<Self>> {
        let (a, b) = (old.metadata()?.len(), new.metadata()?.len());
        let mut maker = Maker {
            old,
            new,
            left: most,
            steps: Vec::new(),
        };
        let fits = maker.walk(0..a, 0..b, DEPTH)?;
        Ok(fits.then_some(Self(maker.steps)))
    }

    /// Escribe el archivo de antes en `out`.
    pub fn apply(&self, new: &File, out: &mut impl Write) -> io::Result<()> {
        for step in &self.0 {
            match step {
                Step::Put(bytes) => out.write_all(bytes)?,
                Step::Keep(range) => {
                    let mut from = new;
                    from.seek(SeekFrom::Start(range.start))?;
                    let size = range.end - range.start;
                    if io::copy(&mut from.take(size), out)? != size {
                        return Err(io::ErrorKind::UnexpectedEof.into());
                    }
                }
            }
        }
        Ok(())
    }

    pub fn to_bytes(&self) -> Vec<u8> {
        let mut out = Vec::new();
        for step in &self.0 {
            match step {
                Step::Keep(r) => {
                    out.push(0);
                    out.extend(r.start.to_le_bytes());
                    out.extend(r.end.to_le_bytes());
                }
                Step::Put(bytes) => {
                    out.push(1);
                    out.extend((bytes.len() as u64).to_le_bytes());
                    out.extend(bytes);
                }
            }
        }
        out
    }

    pub fn from_bytes(mut bytes: &[u8]) -> Option<Self> {
        fn number(bytes: &mut &[u8]) -> Option<u64> {
            let (n, rest) = bytes.split_first_chunk()?;
            *bytes = rest;
            Some(u64::from_le_bytes(*n))
        }
        let mut steps = Vec::new();
        while let Some((kind, rest)) = bytes.split_first() {
            bytes = rest;
            steps.push(match kind {
                0 => Step::Keep(number(&mut bytes)?..number(&mut bytes)?),
                1 => {
                    let size = usize::try_from(number(&mut bytes)?).ok()?;
                    let (put, rest) = bytes.split_at_checked(size)?;
                    bytes = rest;
                    Step::Put(put.to_vec())
                }
                _ => return None,
            });
        }
        Some(Self(steps))
    }
}

struct Maker<'a> {
    old: &'a File,
    new: &'a File,
    /// Lo que aún se puede guardar.
    left: u64,
    steps: Vec<Step>,
}

impl Maker<'_> {
    /// Pasos para rehacer `a`, del viejo, con lo que haya en `b`, del nuevo. `false` si no cabe.
    fn walk(&mut self, mut a: Range<u64>, mut b: Range<u64>, depth: u32) -> io::Result<bool> {
        let head = self.same(&a, &b, false)?;
        self.keep(b.start..b.start + head);
        a.start += head;
        b.start += head;
        let tail = self.same(&a, &b, true)?;
        a.end -= tail;
        b.end -= tail;
        let cut = if size(&a) <= SMALL || size(&b) < ANCHOR as u64 || depth == 0 {
            None
        } else {
            self.anchor(&a, &b)?
        };
        let fits = match cut {
            Some((x, y)) => {
                self.walk(a.start..x, b.start..y, depth - 1)?
                    && self.walk(x..a.end, y..b.end, depth - 1)?
            }
            None => self.put(a)?,
        };
        self.keep(b.end..b.end + tail);
        Ok(fits)
    }

    fn keep(&mut self, range: Range<u64>) {
        if range.is_empty() {
            return;
        }
        match self.steps.last_mut() {
            Some(Step::Keep(last)) if last.end == range.start => last.end = range.end,
            _ => self.steps.push(Step::Keep(range)),
        }
    }

    fn put(&mut self, range: Range<u64>) -> io::Result<bool> {
        let bytes = size(&range);
        if bytes > self.left {
            return Ok(false);
        }
        self.left -= bytes;
        if bytes > 0 {
            let mut out = vec![0; bytes as usize];
            read_at(self.old, range.start, &mut out)?;
            self.steps.push(Step::Put(out));
        }
        Ok(true)
    }

    /// Cuántos bytes coinciden al principio, o al final si `back`.
    fn same(&self, a: &Range<u64>, b: &Range<u64>, back: bool) -> io::Result<u64> {
        let most = size(a).min(size(b));
        let (mut x, mut y) = (vec![0; CHUNK], vec![0; CHUNK]);
        let mut done = 0;
        while done < most {
            let n = (most - done).min(CHUNK as u64);
            let at = |r: &Range<u64>| {
                if back {
                    r.end - done - n
                } else {
                    r.start + done
                }
            };
            let (x, y) = (&mut x[..n as usize], &mut y[..n as usize]);
            read_at(self.old, at(a), x)?;
            read_at(self.new, at(b), y)?;
            let pairs = x.iter().zip(y.iter());
            let differs = |(p, q): (&u8, &u8)| p != q;
            let stop = if back {
                pairs.rev().position(differs)
            } else {
                pairs.into_iter().position(differs)
            };
            if let Some(i) = stop {
                return Ok(done + i as u64);
            }
            done += n;
        }
        Ok(most)
    }

    /// Un trozo de `a` que también está en `b`: dónde empieza en cada uno.
    fn anchor(&self, a: &Range<u64>, b: &Range<u64>) -> io::Result<Option<(u64, u64)>> {
        let room = size(a) - ANCHOR as u64;
        for x in [2, 4, 1].map(|part| a.start + room / 4 * part) {
            let mut piece = [0; ANCHOR];
            read_at(self.old, x, &mut piece)?;
            // Lo normal: el sonido queda a la misma distancia del final, o del principio.
            let mut there = [0; ANCHOR];
            let guesses = [b.end.checked_sub(a.end - x), Some(b.start + (x - a.start))];
            for y in guesses.into_iter().flatten() {
                if y >= b.start && y + ANCHOR as u64 <= b.end {
                    read_at(self.new, y, &mut there)?;
                    if there == piece {
                        return Ok(Some((x, y)));
                    }
                }
            }
            // Un relleno de ceros está en todas partes: encontrarlo no dice nada.
            if piece.iter().any(|v| *v != piece[0])
                && let Some(y) = self.find(&piece, b)?
            {
                return Ok(Some((x, y)));
            }
        }
        Ok(None)
    }

    fn find(&self, piece: &[u8; ANCHOR], within: &Range<u64>) -> io::Result<Option<u64>> {
        let mut bytes = vec![0; CHUNK + ANCHOR - 1];
        let mut at = within.start;
        while at + ANCHOR as u64 <= within.end {
            let n = (within.end - at).min(bytes.len() as u64) as usize;
            read_at(self.new, at, &mut bytes[..n])?;
            let found = bytes[..n]
                .windows(ANCHOR)
                .position(|w| w[0] == piece[0] && w == piece);
            if let Some(i) = found {
                return Ok(Some(at + i as u64));
            }
            at += CHUNK as u64;
        }
        Ok(None)
    }
}

fn size(range: &Range<u64>) -> u64 {
    range.end - range.start
}

fn read_at(mut file: &File, at: u64, into: &mut [u8]) -> io::Result<()> {
    file.seek(SeekFrom::Start(at))?;
    file.read_exact(into)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Bytes que no se repiten, como los del sonido.
    fn noise(seed: u8, n: usize) -> Vec<u8> {
        let mut hash = blake3::Hasher::new();
        hash.update(&[seed]);
        let mut out = vec![0; n];
        hash.finalize_xof().fill(&mut out);
        out
    }

    fn file(parts: &[&[u8]]) -> File {
        let mut f = tempfile::tempfile().unwrap();
        f.write_all(&parts.concat()).unwrap();
        f
    }

    /// Bytes guardados, tras comprobar que se vuelve al de antes.
    fn cost(old: &[&[u8]], new: &[&[u8]]) -> usize {
        let after = file(new);
        let patch = Patch::make(&file(old), &after, 1 << 20).unwrap().unwrap();
        let bytes = patch.to_bytes();
        let mut back = Vec::new();
        let again = Patch::from_bytes(&bytes).unwrap();
        assert_eq!(again, patch);
        again.apply(&after, &mut back).unwrap();
        assert!(back == old.concat());
        bytes.len()
    }

    #[test]
    fn vuelve_al_de_antes_guardando_solo_lo_cambiado() {
        let sound = noise(1, 700_000);
        let (cover, tail) = (noise(2, 90_000), noise(3, 128));
        let zeros = [0u8; 3000];
        assert!(cost(&[&sound], &[&sound]) < 32);
        assert!(cost(&[b"viejo", &sound], &[b"nuevo y mas largo", &sound]) < 100);
        // Cambian el principio y el final, y la carátula se queda.
        let old: &[&[u8]] = &[b"titulo", &cover, &zeros, &sound, &tail];
        let new: &[&[u8]] = &[b"otro", b"genero", &cover, &sound, &tail[..100], b"xx"];
        assert!(cost(old, new) < 8000, "{}", cost(old, new));
        // Al quitar la carátula hay que guardarla.
        assert!((90_000..92_000).contains(&cost(&[b"a", &cover, &sound], &[b"a", &sound])));
        assert!(cost(&[], &[&tail]) < 32);
        assert!(cost(&[&tail], &[]) < 200);
        assert!(cost(&[&sound, &cover], &[&cover, &sound]) < 95_000);
    }

    #[test]
    fn si_cambia_todo_no_vale() {
        let (a, b) = (file(&[&noise(1, 90_000)]), file(&[&noise(2, 90_000)]));
        assert!(Patch::make(&a, &b, 80_000).unwrap().is_none());
        assert!(Patch::make(&a, &b, 90_000).unwrap().is_some());
        for bad in [&[2u8][..], &[0, 1], &[1, 9, 0, 0, 0, 0, 0, 0, 0, 1]] {
            assert!(Patch::from_bytes(bad).is_none());
        }
        let mut out = Vec::new();
        assert!(
            Patch(vec![Step::Keep(0..100_000)])
                .apply(&a, &mut out)
                .is_err()
        );
    }
}
