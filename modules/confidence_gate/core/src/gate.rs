//! The confidence gate: threshold, selection, then fill `rle` and `bbox`.

use std::cmp::Ordering;

use crate::bbox::{bbox, BBox};
use crate::config::GateConfig;
use crate::mask::Mask;
use crate::rle::{encode_rle, rle_to_coco_string};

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

/// Removes instances with `confidence < threshold` or NaN confidence (no error),
/// applies the selection, and fills `rle` and `bbox` of every instance returned
/// (overwriting whatever was there). Empty-mask instances are kept.
pub fn gate(config: &GateConfig, instances: Vec<Instance>) -> Vec<Instance> {
    // `>=` is false for NaN, so NaN confidence is dropped too.
    let mut kept: Vec<Instance> = instances
        .into_iter()
        .filter(|i| i.confidence >= config.threshold())
        .collect();

    if let Some(limit) = config.selection().limit() {
        kept.sort_by(most_confident_first);
        kept.truncate(limit);
    }

    // Only the instances actually output pay for encoding.
    for i in &mut kept {
        i.rle = rle_to_coco_string(&encode_rle(&i.mask));
        i.bbox = bbox(&i.mask);
    }
    kept
}

/// Confidence descending, ties by `instance_id` ascending.
fn most_confident_first(a: &Instance, b: &Instance) -> Ordering {
    b.confidence
        .total_cmp(&a.confidence)
        .then_with(|| a.instance_id.cmp(&b.instance_id))
}
