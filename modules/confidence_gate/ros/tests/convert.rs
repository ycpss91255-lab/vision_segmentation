//! #21: conversion between the ROS messages of vision_interfaces v0.1.0 and
//! the core types, in `confidence_gate_ros::convert`.
//!
//! - `mask_from_image(&Image) -> Result<Mask, ConvertError>`: a mono8
//!   `sensor_msgs/Image` (0 / 255) to a core `Mask` (width, height, row-major
//!   data without the per-row padding of `step`). Any other encoding, a
//!   `step` smaller than `width` or `data.len() != step * height` is an
//!   error, never a panic.
//! - `roi_from_bbox(&BBox) -> RegionOfInterest`: the core bounding box as a
//!   `sensor_msgs/RegionOfInterest` with `do_rectify` false.
//!
//! Needs the vision_interfaces bindings (the module image's devel stage)
//! and a sourced ROS environment, like the rest of this crate.

use confidence_gate_ros::confidence_gate_core::{BBox, Mask};
use confidence_gate_ros::convert::{mask_from_image, roi_from_bbox, ConvertError};
use ros_env::sensor_msgs::msg::{Image, RegionOfInterest};

fn image(encoding: &str, width: u32, height: u32, step: u32, data: Vec<u8>) -> Image {
    Image {
        encoding: encoding.to_owned(),
        width,
        height,
        step,
        data,
        ..Default::default()
    }
}

/// Foreground (non-zero) pattern of a mask, row-major.
fn foreground(mask: &Mask) -> Vec<bool> {
    mask.data().iter().map(|&v| v != 0).collect()
}

fn bools(v: &[u8]) -> Vec<bool> {
    v.iter().map(|&v| v != 0).collect()
}

// --- Image (mono8) -> Mask ----------------------------------------------------

#[test]
fn mono8_without_padding_keeps_size_and_pixels() {
    let px = vec![0, 255, 255, 0, 255, 0];
    let mask = mask_from_image(&image("mono8", 3, 2, 3, px.clone())).expect("valid mono8");
    assert_eq!((mask.width(), mask.height()), (3, 2));
    assert_eq!(mask.data().len(), 6);
    assert_eq!(foreground(&mask), bools(&px));
}

#[test]
fn mono8_with_row_padding_drops_the_padding() {
    // width 3, step 5: two padding bytes per row, set non-zero on purpose.
    let data = vec![
        0, 255, 255, 7, 7, //
        255, 0, 0, 9, 9,
    ];
    let mask = mask_from_image(&image("mono8", 3, 2, 5, data)).expect("valid padded mono8");
    assert_eq!((mask.width(), mask.height()), (3, 2));
    assert_eq!(mask.data().len(), 6, "padding must not reach the mask");
    assert_eq!(foreground(&mask), bools(&[0, 255, 255, 255, 0, 0]));
}

#[test]
fn mono8_padding_on_a_single_column_image() {
    let data = vec![255, 1, 2, 3, 0, 4, 5, 6, 255, 7, 8, 9];
    let mask = mask_from_image(&image("mono8", 1, 3, 4, data)).expect("valid padded mono8");
    assert_eq!((mask.width(), mask.height()), (1, 3));
    assert_eq!(foreground(&mask), vec![true, false, true]);
}

#[test]
fn empty_mono8_image_is_an_empty_mask() {
    let mask = mask_from_image(&image("mono8", 0, 0, 0, vec![])).expect("0x0 mono8");
    assert_eq!((mask.width(), mask.height()), (0, 0));
    assert!(mask.data().is_empty());
}

// --- invalid images are errors, not panics -------------------------------------

fn assert_error(img: Image) -> ConvertError {
    match mask_from_image(&img) {
        Ok(m) => panic!("expected an error, got a {}x{} mask", m.width(), m.height()),
        Err(e) => {
            // A real error type with a message.
            let as_error: &dyn std::error::Error = &e;
            assert!(!as_error.to_string().is_empty());
            e
        }
    }
}

#[test]
fn rgb8_is_rejected_and_named() {
    let e = assert_error(image("rgb8", 1, 1, 3, vec![0, 0, 0]));
    assert!(e.to_string().contains("rgb8"), "message: {e}");
}

#[test]
fn mono16_is_rejected_and_named() {
    let e = assert_error(image("mono16", 1, 1, 2, vec![0, 0]));
    assert!(e.to_string().contains("mono16"), "message: {e}");
}

#[test]
fn empty_encoding_is_rejected() {
    assert_error(image("", 1, 1, 1, vec![0]));
}

#[test]
fn data_shorter_than_step_times_height_is_rejected() {
    assert_error(image("mono8", 3, 2, 3, vec![0; 5]));
}

#[test]
fn data_longer_than_step_times_height_is_rejected() {
    assert_error(image("mono8", 3, 2, 3, vec![0; 7]));
}

#[test]
fn padded_image_missing_its_last_padding_is_rejected() {
    // step 5 x height 2 = 10 bytes expected, 8 given.
    assert_error(image("mono8", 3, 2, 5, vec![0; 8]));
}

#[test]
fn step_smaller_than_width_is_rejected() {
    assert_error(image("mono8", 3, 2, 2, vec![0; 4]));
}

#[test]
fn huge_declared_size_with_little_data_is_rejected_without_panic() {
    assert_error(image("mono8", u32::MAX, u32::MAX, u32::MAX, vec![0; 4]));
}

// --- BBox -> RegionOfInterest -----------------------------------------------------

#[test]
fn bbox_to_region_of_interest() {
    let roi = roi_from_bbox(&BBox {
        x_offset: 1,
        y_offset: 0,
        width: 2,
        height: 2,
    });
    assert_eq!(
        roi,
        RegionOfInterest {
            x_offset: 1,
            y_offset: 0,
            width: 2,
            height: 2,
            do_rectify: false,
        }
    );
}

#[test]
fn empty_bbox_to_zero_region_of_interest() {
    let roi = roi_from_bbox(&BBox {
        x_offset: 0,
        y_offset: 0,
        width: 0,
        height: 0,
    });
    assert_eq!(
        (
            roi.x_offset,
            roi.y_offset,
            roi.width,
            roi.height,
            roi.do_rectify
        ),
        (0, 0, 0, 0, false)
    );
}
