//! Mask construction: data length must equal width * height; errors, never panics.

use confidence_gate_core::{Mask, MaskError};

#[test]
fn new_accepts_matching_length_and_keeps_fields() {
    let m = Mask::new(3, 2, vec![0, 1, 1, 0, 0, 255]).unwrap();
    assert_eq!(m.width(), 3);
    assert_eq!(m.height(), 2);
    assert_eq!(m.data(), &[0, 1, 1, 0, 0, 255]);
}

#[test]
fn new_rejects_too_short_data() {
    assert_eq!(
        Mask::new(2, 2, vec![0; 3]),
        Err(MaskError::DataLengthMismatch {
            expected: 4,
            actual: 3
        })
    );
}

#[test]
fn new_rejects_too_long_data() {
    assert_eq!(
        Mask::new(2, 2, vec![0; 5]),
        Err(MaskError::DataLengthMismatch {
            expected: 4,
            actual: 5
        })
    );
}

#[test]
fn new_rejects_huge_dimensions_without_panicking() {
    // width * height overflows u32; must be compared without overflow/panic.
    let expected = (u32::MAX as usize) * (u32::MAX as usize);
    assert_eq!(
        Mask::new(u32::MAX, u32::MAX, vec![]),
        Err(MaskError::DataLengthMismatch {
            expected,
            actual: 0
        })
    );
}

#[test]
fn new_accepts_zero_sized_masks() {
    assert!(Mask::new(0, 0, vec![]).is_ok());
    assert!(Mask::new(0, 5, vec![]).is_ok());
    assert!(Mask::new(5, 0, vec![]).is_ok());
}

#[test]
fn new_rejects_data_for_zero_sized_mask() {
    assert_eq!(
        Mask::new(0, 0, vec![1]),
        Err(MaskError::DataLengthMismatch {
            expected: 0,
            actual: 1
        })
    );
}
