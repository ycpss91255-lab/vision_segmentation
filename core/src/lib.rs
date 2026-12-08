//! Pure-Rust core of the confidence gate (issue #21, D9: no ROS imports).
//!
//! Filters segmentation instances by confidence, selects All / Best / TopN,
//! and fills in each kept instance's COCO RLE string and bounding box.
//!
//! No parameter defaults live here (D50): defaults belong only in
//! `config/<node>.param.yaml`, so `GateConfig` deliberately has no `Default`.
//!
//! GREEN stage: minimal implementation.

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
        let expected = (width as usize).saturating_mul(height as usize);
        if data.len() != expected {
            return Err(MaskError::DataLengthMismatch { expected, actual: data.len() });
        }
        Ok(Mask { width, height, data })
    }

    pub fn width(&self) -> u32 {
        self.width
    }

    pub fn height(&self) -> u32 {
        self.height
    }

    /// Row-major pixel data.
    pub fn data(&self) -> &[u8] {
        &self.data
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
        if !(0.0..=1.0).contains(&threshold) {
            return Err(ConfigError::ThresholdOutOfRange);
        }
        if selection == Selection::TopN(0) {
            return Err(ConfigError::ZeroTopN);
        }
        Ok(GateConfig { threshold, selection })
    }

    pub fn threshold(&self) -> f32 {
        self.threshold
    }

    pub fn selection(&self) -> Selection {
        self.selection
    }
}

/// Removes instances with `confidence < threshold` or NaN confidence (no error), applies the selection,
/// and fills `rle` and `bbox` of every instance returned.
pub fn gate(config: &GateConfig, instances: Vec<Instance>) -> Vec<Instance> {
    // `>=` is false for NaN, so NaN confidence is dropped too.
    let mut kept: Vec<Instance> = instances
        .into_iter()
        .filter(|i| i.confidence >= config.threshold)
        .collect();

    let limit = match config.selection {
        Selection::All => None,
        Selection::Best => Some(1),
        Selection::TopN(n) => Some(n as usize),
    };
    if let Some(n) = limit {
        kept.sort_by(|a, b| {
            b.confidence
                .total_cmp(&a.confidence)
                .then(a.instance_id.cmp(&b.instance_id))
        });
        kept.truncate(n);
    }

    for i in &mut kept {
        i.rle = rle_to_coco_string(&encode_rle(&i.mask));
        i.bbox = bbox(&i.mask);
    }
    kept
}

/// COCO RLE of a mask (column-major, starts with a background run).
pub fn encode_rle(mask: &Mask) -> Rle {
    let (w, h) = (mask.width as usize, mask.height as usize);
    let mut counts = Vec::new();
    let mut current = false; // background first
    let mut run: u32 = 0;
    for x in 0..w {
        for y in 0..h {
            let fg = mask.data[y * w + x] != 0;
            if fg != current {
                counts.push(run);
                run = 0;
                current = fg;
            }
            run += 1;
        }
    }
    counts.push(run);
    Rle { size: [mask.height, mask.width], counts }
}

/// COCO compressed `counts` string (pycocotools `rleToString`).
pub fn rle_to_coco_string(rle: &Rle) -> String {
    let mut s = String::new();
    for (i, &count) in rle.counts.iter().enumerate() {
        let mut x = count as i64;
        if i > 2 {
            x -= rle.counts[i - 2] as i64;
        }
        loop {
            let mut c = (x & 0x1f) as u8;
            x >>= 5;
            let more = if c & 0x10 != 0 { x != -1 } else { x != 0 };
            if more {
                c |= 0x20;
            }
            s.push((c + 48) as char);
            if !more {
                break;
            }
        }
    }
    s
}

/// Tight bounding box of the foreground; (0, 0, 0, 0) when there is none.
pub fn bbox(mask: &Mask) -> BBox {
    let w = mask.width as usize;
    let mut extent: Option<(u32, u32, u32, u32)> = None; // (x0, y0, x1, y1)
    for (idx, &v) in mask.data.iter().enumerate() {
        if v == 0 {
            continue;
        }
        let (x, y) = ((idx % w) as u32, (idx / w) as u32);
        extent = Some(match extent {
            None => (x, y, x, y),
            Some((x0, y0, x1, y1)) => (x0.min(x), y0.min(y), x1.max(x), y1.max(y)),
        });
    }
    match extent {
        None => BBox { x_offset: 0, y_offset: 0, width: 0, height: 0 },
        Some((x0, y0, x1, y1)) => BBox {
            x_offset: x0,
            y_offset: y0,
            width: x1 - x0 + 1,
            height: y1 - y0 + 1,
        },
    }
}
