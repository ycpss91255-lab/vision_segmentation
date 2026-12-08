//! COCO run-length encoding, compatible with pycocotools (`maskApi.c`).

use crate::mask::Mask;

/// Uncompressed COCO RLE: column-major (Fortran order), first run is background.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Rle {
    /// `[height, width]` (COCO order).
    pub size: [u32; 2],
    /// Alternating background / foreground run lengths, background first
    /// (a leading 0 when the first pixel is foreground).
    pub counts: Vec<u32>,
}

/// COCO RLE of a mask, as pycocotools `rleEncode`: pixels are read
/// column-major and a zero-pixel mask gives `counts == [0]`.
pub fn encode_rle(mask: &Mask) -> Rle {
    let (w, h) = (mask.width() as usize, mask.height() as usize);
    let column_major = (0..w).flat_map(|x| (0..h).map(move |y| mask.is_foreground(x, y)));

    let mut counts = Vec::new();
    let mut current = false; // background first
    let mut run: u32 = 0;
    for fg in column_major {
        if fg != current {
            counts.push(run);
            run = 0;
            current = fg;
        }
        run += 1;
    }
    counts.push(run);

    Rle {
        size: [mask.height(), mask.width()],
        counts,
    }
}

/// COCO compressed `counts` string, as pycocotools `rleToString`.
///
/// From index 3 on, each count is stored as the difference to the count two
/// positions earlier (`i > 2`, matching pycocotools exactly), then written as
/// a 5-bit-per-char signed varint offset by `'0'`.
pub fn rle_to_coco_string(rle: &Rle) -> String {
    let mut s = String::new();
    for (i, &count) in rle.counts.iter().enumerate() {
        let mut x = i64::from(count);
        if i > 2 {
            x -= i64::from(rle.counts[i - 2]);
        }
        push_varint(&mut s, x);
    }
    s
}

/// Low 5 bits of each char carry data, bit 0x20 means "more chars follow".
fn push_varint(s: &mut String, mut x: i64) {
    const DATA_BITS: u32 = 5;
    const DATA_MASK: i64 = 0x1f;
    const SIGN_BIT: u8 = 0x10;
    const MORE_BIT: u8 = 0x20;
    const OFFSET: u8 = b'0';

    loop {
        let mut c = (x & DATA_MASK) as u8;
        x >>= DATA_BITS; // arithmetic shift: keeps the sign
                         // Done once the remaining bits are just the sign extension of `c`.
        let more = if c & SIGN_BIT != 0 { x != -1 } else { x != 0 };
        if more {
            c |= MORE_BIT;
        }
        s.push(char::from(c + OFFSET));
        if !more {
            break;
        }
    }
}
