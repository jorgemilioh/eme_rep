//! Carátulas: una sola copia por imagen, en los tamaños que usa la interfaz.

use std::{
    collections::HashMap,
    fs,
    io::{self, Cursor},
    path::{Path, PathBuf},
    sync::{Arc, Mutex, OnceLock},
};

use image::{DynamicImage, ImageReader, Limits, RgbImage, codecs::jpeg::JpegEncoder, imageops};

/// Para listas.
pub const SMALL: &str = "s";
/// Para el reproductor.
pub const LARGE: &str = "l";
/// Fondo ya desenfocado; al ampliarlo no se nota que es pequeño.
pub const BLURRED: &str = "b";
/// Imagen que el usuario pone de fondo de la app.
pub const WIDE: &str = "f";

const SMALL_PX: u32 = 256;
const LARGE_PX: u32 = 1080;
const WIDE_PX: u32 = 1920;
const BLURRED_PX: u32 = 96;
const MAX_BYTES: usize = 40 * 1024 * 1024;
/// 6300 × 6300. Una imagen de pocos kB puede pedir gigas al abrirla.
const MAX_PIXELS: u64 = 40_000_000;
const MAX_ALLOC: u64 = 256 * 1024 * 1024;
/// A partir de aquí se abren de una en una: el escaneo procesa varias a la vez.
const BIG_PIXELS: u64 = 9_000_000;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Cover {
    pub name: String,
    /// `0xRRGGBB`
    pub color: u32,
}

type Slot = Arc<OnceLock<Option<u32>>>;

/// Las canciones de un álbum traen la misma imagen: se procesa una vez por escaneo.
pub struct Artwork {
    dir: PathBuf,
    done: Mutex<HashMap<String, Slot>>,
    big: Mutex<()>,
}

impl Artwork {
    pub fn new(dir: &Path) -> io::Result<Self> {
        fs::create_dir_all(dir)?;
        Ok(Self {
            dir: dir.to_owned(),
            done: Mutex::default(),
            big: Mutex::default(),
        })
    }

    /// Como `store`, sin leer entero un archivo que no puede ser una carátula.
    pub fn store_file(&self, path: &Path) -> Option<Cover> {
        let size = fs::metadata(path).ok()?.len();
        (size <= MAX_BYTES as u64).then(|| self.store(&fs::read(path).ok()?))?
    }

    /// `None` si la imagen no se puede leer.
    pub fn store(&self, bytes: &[u8]) -> Option<Cover> {
        if bytes.is_empty() || bytes.len() > MAX_BYTES {
            return None;
        }
        let name = blake3::hash(bytes).to_hex()[..32].to_owned();
        let slot = self
            .done
            .lock()
            .expect("sin pánicos con el cerrojo")
            .entry(name.clone())
            .or_default()
            .clone();
        let color = (*slot.get_or_init(|| self.process(&name, bytes)))?;
        Some(Cover { name, color })
    }

    /// Guarda una imagen para el fondo de la app. `None` si no se puede leer.
    pub fn store_wide(&self, bytes: &[u8]) -> Option<Cover> {
        if bytes.is_empty() || bytes.len() > MAX_BYTES {
            return None;
        }
        let name = blake3::hash(bytes).to_hex()[..32].to_owned();
        let image = self.open(bytes, WIDE_PX)?.to_rgb8();
        save(&file(&self.dir, &name, WIDE), &image, 85).ok()?;
        Some(Cover {
            color: main_color(&image),
            name,
        })
    }

    fn process(&self, name: &str, bytes: &[u8]) -> Option<u32> {
        let small_path = file(&self.dir, name, SMALL);
        // La pequeña se escribe la última: si está, están todas.
        if let Ok(small) = image::open(&small_path) {
            return Some(main_color(&small.to_rgb8()));
        }
        let large = self.open(bytes, LARGE_PX)?;
        let small = fit(large.clone(), SMALL_PX);
        let blurred = imageops::blur(&fit(small.clone(), BLURRED_PX).to_rgb8(), 6.0);
        save(&file(&self.dir, name, LARGE), &large.to_rgb8(), 88).ok()?;
        save(&file(&self.dir, name, BLURRED), &blurred, 85).ok()?;
        let small = small.to_rgb8();
        save(&small_path, &small, 85).ok()?;
        Some(main_color(&small))
    }
}

impl Artwork {
    /// Mira cuánto mide antes de abrirla. La deja en `most` puntos por el lado largo.
    fn open(&self, bytes: &[u8], most: u32) -> Option<DynamicImage> {
        let reader = || {
            ImageReader::new(Cursor::new(bytes))
                .with_guessed_format()
                .ok()
        };
        let (w, h) = reader()?.into_dimensions().ok()?;
        let pixels = u64::from(w) * u64::from(h);
        if pixels > MAX_PIXELS {
            return None;
        }
        let _one =
            (pixels > BIG_PIXELS).then(|| self.big.lock().unwrap_or_else(|e| e.into_inner()));
        let mut limits = Limits::default();
        limits.max_alloc = Some(MAX_ALLOC);
        let mut reader = reader()?;
        reader.limits(limits);
        Some(fit(reader.decode().ok()?, most))
    }
}

pub fn file(dir: &Path, name: &str, size: &str) -> PathBuf {
    dir.join(format!("{name}_{size}.jpg"))
}

fn fit(image: DynamicImage, max: u32) -> DynamicImage {
    let (w, h) = (image.width(), image.height());
    if w.max(h) <= max {
        return image;
    }
    let scale = f64::from(max) / f64::from(w.max(h));
    let side = |v: u32| ((f64::from(v) * scale).round() as u32).max(1);
    let source = DynamicImage::ImageRgb8(image.into_rgb8());
    let mut target = DynamicImage::new_rgb8(side(w), side(h));
    match fast_image_resize::Resizer::new().resize(&source, &mut target, None) {
        Ok(()) => target,
        Err(_) => source.thumbnail(max, max),
    }
}

/// Escribe aparte y renombra, para que un corte no deje media imagen.
fn save(path: &Path, image: &RgbImage, quality: u8) -> io::Result<()> {
    let mut bytes = Vec::new();
    JpegEncoder::new_with_quality(&mut bytes, quality)
        .encode_image(image)
        .map_err(io::Error::other)?;
    let partial = path.with_extension("tmp");
    fs::write(&partial, bytes)?;
    fs::rename(partial, path)
}

/// El tono vivo que más ocupa; si la imagen es casi gris, su media.
fn main_color(image: &RgbImage) -> u32 {
    #[derive(Clone, Copy, Default)]
    struct Bucket {
        weight: f32,
        rgb: [f32; 3],
    }
    let mut hues = [Bucket::default(); 24];
    let mut all = Bucket::default();
    for pixel in image.pixels() {
        let [r, g, b] = pixel.0.map(|v| f32::from(v) / 255.0);
        let (max, min) = (r.max(g).max(b), r.min(g).min(b));
        let chroma = max - min;
        let add = |bucket: &mut Bucket, weight: f32| {
            bucket.weight += weight;
            for (sum, v) in bucket.rgb.iter_mut().zip([r, g, b]) {
                *sum += v * weight;
            }
        };
        add(&mut all, 1.0);
        if chroma > 0.12 {
            let hue = if max == r {
                ((g - b) / chroma).rem_euclid(6.0)
            } else if max == g {
                (b - r) / chroma + 2.0
            } else {
                (r - g) / chroma + 4.0
            };
            add(&mut hues[(hue * 4.0) as usize % 24], chroma * chroma);
        }
    }
    let vivid = hues
        .into_iter()
        .max_by(|a, b| a.weight.total_cmp(&b.weight))
        .unwrap_or_default();
    let chosen = if vivid.weight > all.weight * 0.004 {
        vivid
    } else {
        all
    };
    let weight = chosen.weight.max(f32::EPSILON);
    chosen.rgb.iter().fold(0, |rgb, v| {
        (rgb << 8) | ((v / weight * 255.0).round() as u32).min(255)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use image::Rgb;

    fn png(image: RgbImage) -> Vec<u8> {
        let mut out = io::Cursor::new(Vec::new());
        image.write_to(&mut out, image::ImageFormat::Png).unwrap();
        out.into_inner()
    }

    #[test]
    fn guarda_un_fondo() {
        let dir = tempfile::tempdir().unwrap();
        let art = Artwork::new(dir.path()).unwrap();
        let bytes = png(RgbImage::from_pixel(2400, 1200, Rgb([20, 30, 200])));
        let wide = art.store_wide(&bytes).unwrap();
        let saved = image::open(file(dir.path(), &wide.name, WIDE)).unwrap();
        assert_eq!((saved.width(), saved.height()), (1920, 960));
        assert_eq!(art.store_wide(b"no es una imagen"), None);
    }

    #[test]
    fn guarda_una_copia_en_tres_tamanos() {
        let dir = tempfile::tempdir().unwrap();
        let art = Artwork::new(dir.path()).unwrap();
        let bytes = png(RgbImage::from_pixel(2000, 1000, Rgb([200, 30, 40])));
        let cover = art.store(&bytes).unwrap();
        assert_eq!(art.store(&bytes), Some(cover.clone()));
        assert_eq!(fs::read_dir(dir.path()).unwrap().count(), 3);
        let large = image::open(file(dir.path(), &cover.name, LARGE)).unwrap();
        assert_eq!((large.width(), large.height()), (1080, 540));
        // Otro escaneo la reconoce sin rehacerla y con el mismo color.
        let again = Artwork::new(dir.path()).unwrap().store(&bytes).unwrap();
        assert_eq!(again.name, cover.name);
    }

    #[test]
    fn el_color_ignora_el_fondo_negro() {
        let image = RgbImage::from_fn(100, 100, |x, _| {
            if x < 80 {
                Rgb([5, 5, 5])
            } else {
                Rgb([220, 40, 40])
            }
        });
        let color = main_color(&image);
        assert!((color >> 16) > 200 && (color & 0xFF) < 60, "{color:06x}");
    }

    #[test]
    fn rechaza_las_desmesuradas_sin_abrirlas() {
        let dir = tempfile::tempdir().unwrap();
        let art = Artwork::new(dir.path()).unwrap();
        // En blanco ocupan poco; abiertas, más de 120 MB.
        let flat = |w, h| png(RgbImage::new(w, h));
        for bomb in [flat(8_000, 5_100), flat(41_000_000, 1)] {
            assert!(bomb.len() < 2_000_000, "{}", bomb.len());
            assert_eq!(art.store(&bomb), None);
        }
        // Una de estudio, grande de verdad, sí entra.
        let cover = art.store(&flat(4000, 4000)).unwrap();
        assert!(file(dir.path(), &cover.name, LARGE).exists());
    }

    #[test]
    fn rechaza_lo_que_no_es_imagen() {
        let dir = tempfile::tempdir().unwrap();
        let art = Artwork::new(dir.path()).unwrap();
        assert_eq!(art.store(b"no soy una imagen"), None);
        assert_eq!(art.store(b""), None);
    }
}
