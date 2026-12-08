//! Conversion between the vision_interfaces / sensor_msgs messages and the
//! core types (ros_node-rs doc/node-spec.md, "核心與外層": message conversion lives in
//! the ros crate).

use std::fmt;

use confidence_gate_core::{BBox, Mask};
use ros_env::sensor_msgs::msg::{Image, RegionOfInterest};

/// The only mask encoding accepted (vision_interfaces Instance: mono8, 0 / 255).
pub const MASK_ENCODING: &str = "mono8";

/// A mask image that is not a valid mono8 image.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ConvertError {
    /// Encoding other than mono8.
    Encoding(String),
    /// `step` is smaller than `width`.
    StepTooSmall { step: u32, width: u32 },
    /// `data.len()` is not `step * height`.
    DataLength { expected: u64, actual: usize },
}

impl fmt::Display for ConvertError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            ConvertError::Encoding(e) => {
                write!(
                    f,
                    "mask encoding '{e}' is not supported (expected {MASK_ENCODING})"
                )
            }
            ConvertError::StepTooSmall { step, width } => {
                write!(f, "mask step {step} is smaller than its width {width}")
            }
            ConvertError::DataLength { expected, actual } => write!(
                f,
                "mask data length {actual} does not match step * height = {expected}"
            ),
        }
    }
}

impl std::error::Error for ConvertError {}

/// A mono8 image as a core [`Mask`]: same size, row padding (`step - width`
/// bytes per row) dropped. Never panics on inconsistent sizes.
pub fn mask_from_image(image: &Image) -> Result<Mask, ConvertError> {
    if image.encoding != MASK_ENCODING {
        return Err(ConvertError::Encoding(image.encoding.clone()));
    }
    let (width, height, step) = (image.width, image.height, image.step);
    if step < width {
        return Err(ConvertError::StepTooSmall { step, width });
    }
    // u32 * u32 always fits in u64.
    let expected = u64::from(step) * u64::from(height);
    if image.data.len() as u64 != expected {
        return Err(ConvertError::DataLength {
            expected,
            actual: image.data.len(),
        });
    }
    // The length matches, so every row slice below is in bounds.
    let (width, step) = (width as usize, step as usize);
    let data = if step == width {
        image.data.clone()
    } else {
        image
            .data
            .chunks_exact(step)
            .flat_map(|row| &row[..width])
            .copied()
            .collect()
    };
    Mask::new(image.width, height, data).map_err(|_| ConvertError::DataLength {
        expected,
        actual: image.data.len(),
    })
}

/// A core bounding box as a `sensor_msgs/RegionOfInterest` (`do_rectify` false).
pub fn roi_from_bbox(bbox: &BBox) -> RegionOfInterest {
    RegionOfInterest {
        x_offset: bbox.x_offset,
        y_offset: bbox.y_offset,
        width: bbox.width,
        height: bbox.height,
        do_rectify: false,
    }
}
