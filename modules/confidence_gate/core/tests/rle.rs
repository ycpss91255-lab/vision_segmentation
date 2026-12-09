use confidence_gate_core::{encode_rle, rle_to_coco_string, Mask, Rle};

fn rle(h: u32, w: u32, counts: &[u32]) -> Rle {
    Rle {
        size: [h, w],
        counts: counts.to_vec(),
    }
}

#[test]
fn encode_3x2_column_major() {
    #[rustfmt::skip]
    let m = Mask::new(3, 2, vec![
        0, 1, 1,
        0, 0, 1,
    ]).unwrap();
    assert_eq!(encode_rle(&m), rle(2, 3, &[2, 1, 1, 2]));
}

#[test]
fn encode_is_column_major_not_row_major() {
    let m = Mask::new(2, 2, vec![1, 0, 1, 0]).unwrap();
    assert_eq!(encode_rle(&m), rle(2, 2, &[0, 2, 2]));
}

#[test]
fn encode_foreground_first_starts_with_zero() {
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
    let m = Mask::new(3, 1, vec![255, 1, 0]).unwrap();
    assert_eq!(encode_rle(&m), rle(1, 3, &[0, 2, 1]));
}

#[test]
fn encode_3x3_mask() {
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

#[test]
fn string_single_small_count() {
    assert_eq!(rle_to_coco_string(&rle(2, 3, &[6])), "6");
}

#[test]
fn string_zero_count() {
    assert_eq!(rle_to_coco_string(&rle(2, 3, &[0, 6])), "06");
}

#[test]
fn string_zero_pixel_mask() {
    assert_eq!(rle_to_coco_string(&rle(0, 0, &[0])), "0");
}

#[test]
fn string_no_delta_before_index_3() {
    assert_eq!(rle_to_coco_string(&rle(2, 3, &[2, 1, 1, 2])), "2111");
}

#[test]
fn string_value_16_needs_continuation() {
    assert_eq!(rle_to_coco_string(&rle(4, 4, &[16])), "`0");
}

#[test]
fn string_multi_char_value_100() {
    assert_eq!(rle_to_coco_string(&rle(10, 10, &[100])), "T3");
}

#[test]
fn string_negative_delta_single_char() {
    assert_eq!(rle_to_coco_string(&rle(3, 3, &[2, 5, 1, 1])), "251L");
}

#[test]
fn string_negative_delta_multi_char() {
    assert_eq!(rle_to_coco_string(&rle(102, 1, &[0, 100, 1, 1])), "0T31mL");
}

#[test]
fn string_of_encoded_mask() {
    #[rustfmt::skip]
    let m = Mask::new(3, 3, vec![
        0, 1, 1,
        0, 1, 0,
        1, 1, 1,
    ]).unwrap();
    assert_eq!(rle_to_coco_string(&encode_rle(&m)), "251L");
}
