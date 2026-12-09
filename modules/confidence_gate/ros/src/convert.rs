use std::fmt;

use confidence_gate_core::{BBox, Mask};
use ros_env::sensor_msgs::msg::{Image, RegionOfInterest};

pub const MASK_ENCODING: &str = "mono8";

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ConvertError {
    Encoding(String),
    StepTooSmall { step: u32, width: u32 },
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

pub fn mask_from_image(image: &Image) -> Result<Mask, ConvertError> {
    if image.encoding != MASK_ENCODING {
        return Err(ConvertError::Encoding(image.encoding.clone()));
    }
    let (width, height, step) = (image.width, image.height, image.step);
    if step < width {
        return Err(ConvertError::StepTooSmall { step, width });
    }
    let expected = u64::from(step) * u64::from(height);
    if image.data.len() as u64 != expected {
        return Err(ConvertError::DataLength {
            expected,
            actual: image.data.len(),
        });
    }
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

pub fn roi_from_bbox(bbox: &BBox) -> RegionOfInterest {
    RegionOfInterest {
        x_offset: bbox.x_offset,
        y_offset: bbox.y_offset,
        width: bbox.width,
        height: bbox.height,
        do_rectify: false,
    }
}
