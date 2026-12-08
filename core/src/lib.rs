//! Pure-Rust core of the confidence gate (issue #21, D9: no ROS imports).
//!
//! Filters segmentation instances by confidence, selects All / Best / TopN,
//! and fills in each kept instance's COCO RLE string and bounding box.
//!
//! No parameter defaults live here (D50): defaults belong only in
//! `config/<node>.param.yaml`, so `GateConfig` deliberately has no `Default`.
//!
//! RED stage: only types and signatures exist; bodies are `todo!()`.

/// Binary mask, row-major, `data.len() == width * height`; non-zero = foreground.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Mask {
    width: u32,
    height: u32,
    data: Vec<u8>,
}

/// Error building a [`Mask`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum MaskError {
    /// `data.len()` does not equal `width * height`.
    DataLengthMismatch { expected: usize, actual: usize },
}

impl Mask {
    /// Builds a mask, rejecting data whose length is not `width * height`.
    pub fn new(width: u32, height: u32, data: Vec<u8>) -> Result<Mask, MaskError> {
        let _ = (width, height, data);
        todo!("Mask::new")
    }

    pub fn width(&self) -> u32 {
        todo!("Mask::width")
    }

    pub fn height(&self) -> u32 {
        todo!("Mask::height")
    }

    /// Row-major pixel data.
    pub fn data(&self) -> &[u8] {
        todo!("Mask::data")
    }
}

/// Bounding box in pixels (mirrors `sensor_msgs/RegionOfInterest` fields).
/// An empty mask has bbox (0, 0, 0, 0).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct BBox {
    pub x_offset: u32,
    pub y_offset: u32,
    pub width: u32,
    pub height: u32,
}

/// One segmented object.
#[derive(Debug, Clone, PartialEq)]
pub struct Instance {
    pub instance_id: u32,
    pub confidence: f32,
    pub mask: Mask,
    /// COCO compressed-counts RLE string; filled in by [`gate`].
    pub rle: String,
    /// Filled in by [`gate`].
    pub bbox: BBox,
}

/// Uncompressed COCO RLE: column-major (Fortran order), first run is background.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Rle {
    /// `[height, width]` (COCO order).
    pub size: [u32; 2],
    pub counts: Vec<u32>,
}

/// Which of the instances that passed the threshold are output.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Selection {
    /// Every instance at or above the threshold, in input order.
    All,
    /// The single most confident one (ties: smallest `instance_id`).
    Best,
    /// The N most confident, by confidence descending then `instance_id` ascending.
    TopN(u32),
}

/// Error validating a [`GateConfig`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ConfigError {
    /// Threshold is NaN or outside `[0, 1]`.
    ThresholdOutOfRange,
    /// `Selection::TopN(0)`.
    ZeroTopN,
}

/// Validated gate parameters. Intentionally no `Default` (D50).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct GateConfig {
    threshold: f32,
    selection: Selection,
}

impl GateConfig {
    /// Validates: threshold in `[0, 1]` (not NaN), `TopN(n)` needs `n >= 1`.
    pub fn new(threshold: f32, selection: Selection) -> Result<GateConfig, ConfigError> {
        let _ = (threshold, selection);
        todo!("GateConfig::new")
    }

    pub fn threshold(&self) -> f32 {
        todo!("GateConfig::threshold")
    }

    pub fn selection(&self) -> Selection {
        todo!("GateConfig::selection")
    }
}

/// Removes instances with `confidence < threshold` or NaN confidence (no error), applies the selection,
/// and fills `rle` and `bbox` of every instance returned.
pub fn gate(config: &GateConfig, instances: Vec<Instance>) -> Vec<Instance> {
    let _ = (config, instances);
    todo!("gate")
}

/// COCO RLE of a mask (column-major, starts with a background run).
pub fn encode_rle(mask: &Mask) -> Rle {
    let _ = mask;
    todo!("encode_rle")
}

/// COCO compressed `counts` string (pycocotools `rleToString`).
pub fn rle_to_coco_string(rle: &Rle) -> String {
    let _ = rle;
    todo!("rle_to_coco_string")
}

/// Tight bounding box of the foreground; (0, 0, 0, 0) when there is none.
pub fn bbox(mask: &Mask) -> BBox {
    let _ = mask;
    todo!("bbox")
}
