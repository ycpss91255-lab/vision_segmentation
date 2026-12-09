use confidence_gate_core::{bbox, BBox, Mask};

fn b(x_offset: u32, y_offset: u32, width: u32, height: u32) -> BBox {
    BBox {
        x_offset,
        y_offset,
        width,
        height,
    }
}

#[test]
fn single_pixel() {
    #[rustfmt::skip]
    let m = Mask::new(4, 3, vec![
        0, 0, 0, 0,
        0, 0, 1, 0,
        0, 0, 0, 0,
    ]).unwrap();
    assert_eq!(bbox(&m), b(2, 1, 1, 1));
}

#[test]
fn rectangle() {
    #[rustfmt::skip]
    let m = Mask::new(5, 3, vec![
        0, 1, 1, 1, 0,
        0, 1, 1, 1, 0,
        0, 0, 0, 0, 0,
    ]).unwrap();
    assert_eq!(bbox(&m), b(1, 0, 3, 2));
}

#[test]
fn two_disjoint_blobs_span_both() {
    #[rustfmt::skip]
    let m = Mask::new(5, 4, vec![
        1, 0, 0, 0, 0,
        0, 0, 0, 0, 0,
        0, 0, 0, 1, 0,
        0, 0, 0, 0, 0,
    ]).unwrap();
    assert_eq!(bbox(&m), b(0, 0, 4, 3));
}

#[test]
fn any_non_zero_value_is_foreground() {
    #[rustfmt::skip]
    let m = Mask::new(3, 3, vec![
        0,   0, 0,
        0, 255, 0,
        0,   0, 7,
    ]).unwrap();
    assert_eq!(bbox(&m), b(1, 1, 2, 2));
}

#[test]
fn full_mask_covers_everything() {
    let m = Mask::new(3, 2, vec![1; 6]).unwrap();
    assert_eq!(bbox(&m), b(0, 0, 3, 2));
}

#[test]
fn all_background_is_zero_box() {
    let m = Mask::new(4, 3, vec![0; 12]).unwrap();
    assert_eq!(bbox(&m), b(0, 0, 0, 0));
}

#[test]
fn zero_sized_masks_are_zero_box() {
    assert_eq!(bbox(&Mask::new(0, 0, vec![]).unwrap()), b(0, 0, 0, 0));
    assert_eq!(bbox(&Mask::new(0, 4, vec![]).unwrap()), b(0, 0, 0, 0));
    assert_eq!(bbox(&Mask::new(4, 0, vec![]).unwrap()), b(0, 0, 0, 0));
}
