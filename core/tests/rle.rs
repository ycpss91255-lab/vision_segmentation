//! COCO RLE known answers.
//!
//! encode_rle follows pycocotools `rleEncode`: pixels are read column-major
//! (Fortran order: down each column, then the next column), counts alternate
//! background/foreground run lengths and always start with a background run
//! (0 if the first pixel is foreground). `size` is [height, width].
//! For a zero-pixel mask `rleEncode` emits a single 0 run -> counts [0].
//!
//! rle_to_coco_string follows pycocotools `rleToString` (maskApi.c):
//!   for i in 0..n:
//!     x = counts[i] as signed; if i > 2 { x -= counts[i-2] }
//!     loop { c = x & 0x1f; x >>= 5 (arithmetic);
//!            more = if c & 0x10 != 0 { x != -1 } else { x != 0 };
//!            if more { c |= 0x20 }; push(c + 48); if !more break }
//! (note: delta against counts[i-2] only from index 3 on: `i > 2`.)

use confidence_gate_core::{encode_rle, rle_to_coco_string, Mask, Rle};

fn rle(h: u32, w: u32, counts: &[u32]) -> Rle {
    Rle {
        size: [h, w],
        counts: counts.to_vec(),
    }
}

// ---------- encode_rle ----------

#[test]
fn encode_3x2_column_major() {
    // width 3, height 2, row-major:
    //   row0: 0 1 1
    //   row1: 0 0 1
    // column-major: col0 = 0,0  col1 = 1,0  col2 = 1,1
    //   sequence 0 0 1 0 1 1 -> runs bg2 fg1 bg1 fg2 -> [2, 1, 1, 2]
    #[rustfmt::skip]
    let m = Mask::new(3, 2, vec![
        0, 1, 1,
        0, 0, 1,
    ]).unwrap();
    assert_eq!(encode_rle(&m), rle(2, 3, &[2, 1, 1, 2]));
}

#[test]
fn encode_is_column_major_not_row_major() {
    // width 2, height 2: row0 = 1 0, row1 = 1 0 (left column set).
    // column-major: 1 1 0 0 -> [0, 2, 2]   (row-major would give [0,1,1,1,1])
    let m = Mask::new(2, 2, vec![1, 0, 1, 0]).unwrap();
    assert_eq!(encode_rle(&m), rle(2, 2, &[0, 2, 2]));
}

#[test]
fn encode_foreground_first_starts_with_zero() {
    // width 3, height 1: 1 1 0 -> fg first -> [0, 2, 1]
    let m = Mask::new(3, 1, vec![1, 1, 0]).unwrap();
    assert_eq!(encode_rle(&m), rle(1, 3, &[0, 2, 1]));
}

#[test]
fn encode_all_background() {
    let m = Mask::new(3, 2, vec![0; 6]).unwrap();
    assert_eq!(encode_rle(&m), rle(2, 3, &[6]));
}

#[test]
fn encode_all_foreground() {
    let m = Mask::new(3, 2, vec![1; 6]).unwrap();
    assert_eq!(encode_rle(&m), rle(2, 3, &[0, 6]));
}

#[test]
fn encode_any_non_zero_is_foreground() {
    // 255 and 1 must not start a new run: width 3, height 1: 255 1 0 -> [0, 2, 1]
    let m = Mask::new(3, 1, vec![255, 1, 0]).unwrap();
    assert_eq!(encode_rle(&m), rle(1, 3, &[0, 2, 1]));
}

#[test]
fn encode_3x3_mask() {
    // width 3, height 3, row-major:
    //   row0: 0 1 1
    //   row1: 0 1 0
    //   row2: 1 1 1
    // column-major: col0 = 0 0 1, col1 = 1 1 1, col2 = 1 0 1
    //   0 0 | 1 1 1 1 1 | 0 | 1 -> [2, 5, 1, 1]
    #[rustfmt::skip]
    let m = Mask::new(3, 3, vec![
        0, 1, 1,
        0, 1, 0,
        1, 1, 1,
    ]).unwrap();
    assert_eq!(encode_rle(&m), rle(3, 3, &[2, 5, 1, 1]));
}

#[test]
fn encode_zero_sized_masks_do_not_panic() {
    // pycocotools rleEncode on zero pixels emits one empty background run.
    assert_eq!(
        encode_rle(&Mask::new(0, 0, vec![]).unwrap()),
        rle(0, 0, &[0])
    );
    assert_eq!(
        encode_rle(&Mask::new(4, 0, vec![]).unwrap()),
        rle(0, 4, &[0])
    );
    assert_eq!(
        encode_rle(&Mask::new(0, 4, vec![]).unwrap()),
        rle(4, 0, &[0])
    );
}

#[test]
fn encode_counts_sum_to_pixel_count() {
    #[rustfmt::skip]
    let m = Mask::new(4, 3, vec![
        1, 0, 0, 1,
        0, 1, 1, 0,
        1, 0, 1, 1,
    ]).unwrap();
    let r = encode_rle(&m);
    assert_eq!(r.size, [3, 4]);
    assert_eq!(r.counts.iter().sum::<u32>(), 12);
}

// ---------- rle_to_coco_string ----------

#[test]
fn string_single_small_count() {
    // [6]: x=6 -> c=6, x=0, more=false -> char 6+48 = '6'
    assert_eq!(rle_to_coco_string(&rle(2, 3, &[6])), "6");
}

#[test]
fn string_zero_count() {
    // [0, 6]: '0' (0+48), '6'
    assert_eq!(rle_to_coco_string(&rle(2, 3, &[0, 6])), "06");
}

#[test]
fn string_zero_pixel_mask() {
    assert_eq!(rle_to_coco_string(&rle(0, 0, &[0])), "0");
}

#[test]
fn string_no_delta_before_index_3() {
    // [2, 1, 1, 2]: i0 '2', i1 '1', i2 x=1 (no delta at i=2) '1',
    // i3 x = 2 - counts[1] = 2 - 1 = 1 -> '1'  => "2111"
    assert_eq!(rle_to_coco_string(&rle(2, 3, &[2, 1, 1, 2])), "2111");
}

#[test]
fn string_value_16_needs_continuation() {
    // [16]: c = 16 & 0x1f = 16, x = 0; c & 0x10 set -> more = (x != -1) = true
    //   -> c |= 0x20 -> 48, +48 = 96 '`'; next x=0: c=0, more=false -> '0'
    assert_eq!(rle_to_coco_string(&rle(4, 4, &[16])), "`0");
}

#[test]
fn string_multi_char_value_100() {
    // [100]: c = 100 & 31 = 4, x = 3; more = (x != 0) -> c = 4|32 = 36 -> 84 'T'
    //        c = 3, x = 0, more=false -> 51 '3'  => "T3"
    assert_eq!(rle_to_coco_string(&rle(10, 10, &[100])), "T3");
}

#[test]
fn string_negative_delta_single_char() {
    // [2, 5, 1, 1]: '2' '5' '1', i3 x = 1 - 5 = -4:
    //   c = -4 & 31 = 28, x = -4 >> 5 = -1; c & 0x10 set -> more = (x != -1) = false
    //   -> 28 + 48 = 76 'L'  => "251L"
    assert_eq!(rle_to_coco_string(&rle(3, 3, &[2, 5, 1, 1])), "251L");
}

#[test]
fn string_negative_delta_multi_char() {
    // [0, 100, 1, 1]: '0', "T3" (see above), '1',
    // i3 x = 1 - 100 = -99:
    //   c = -99 & 31 = 29, x = -99 >> 5 = -4; c & 0x10 set -> more = (-4 != -1) = true
    //   -> c = 29|32 = 61 -> 109 'm'
    //   c = -4 & 31 = 28, x = -4 >> 5 = -1; more = (-1 != -1) = false -> 76 'L'
    //   => "0T31mL"
    assert_eq!(rle_to_coco_string(&rle(102, 1, &[0, 100, 1, 1])), "0T31mL");
}

#[test]
fn string_of_encoded_mask() {
    // End-to-end on the 3x3 mask from encode_3x3_mask: [2,5,1,1] -> "251L".
    #[rustfmt::skip]
    let m = Mask::new(3, 3, vec![
        0, 1, 1,
        0, 1, 0,
        1, 1, 1,
    ]).unwrap();
    assert_eq!(rle_to_coco_string(&encode_rle(&m)), "251L");
}
