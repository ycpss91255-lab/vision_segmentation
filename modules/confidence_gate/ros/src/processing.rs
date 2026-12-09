//! What the node does to each message: the `processing.*` parameters as a
//! validated [`GateConfig`], and one `SegmentationResult` through the core
//! gate.
//!
//! The parameters are mandatory: their defaults live in the repo parameter
//! file, never in code (ros_node-rs doc/node-spec.md, "參數分層"). A missing
//! or invalid value is an error that names the parameter.

use std::fmt;
use std::sync::Arc;

use confidence_gate_core::{gate, GateConfig, Instance, Selection};
use rclrs::{MandatoryParameter, Node};
use ros_env::vision_interfaces::msg::SegmentationResult;

use crate::convert::{mask_from_image, roi_from_bbox, ConvertError};

/// Instances below this confidence are dropped.
pub const THRESHOLD_PARAM: &str = "processing.confidence_threshold";
/// `all` | `best` | `top_n`.
pub const SELECTION_PARAM: &str = "processing.selection";
/// Instances kept with `selection` `top_n`; checked whatever the selection.
pub const TOP_N_PARAM: &str = "processing.top_n";

/// The gate config, plus the parameters it was read from.
///
/// Keeps the parameters declared: rclrs undeclares a parameter when its
/// handle is dropped, so hold the `Processing` as long as the node uses it.
pub struct Processing {
    config: GateConfig,
    _threshold: MandatoryParameter<f64>,
    _selection: MandatoryParameter<Arc<str>>,
    _top_n: MandatoryParameter<i64>,
}

impl Processing {
    /// The validated config to run the gate with.
    pub fn config(&self) -> GateConfig {
        self.config
    }
}

impl fmt::Debug for Processing {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_tuple("Processing").field(&self.config).finish()
    }
}

/// A `processing.*` parameter is missing, has the wrong type or an invalid
/// value.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ProcessingError {
    param: &'static str,
    reason: String,
}

impl ProcessingError {
    /// Full parameter name, e.g. `processing.top_n`.
    pub fn param(&self) -> &str {
        self.param
    }
}

impl fmt::Display for ProcessingError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "parameter '{}': {}", self.param, self.reason)
    }
}

impl std::error::Error for ProcessingError {}

/// Declares the `processing.*` parameters and validates them.
pub fn declare(node: &Node) -> Result<Processing, ProcessingError> {
    let threshold = node
        .declare_parameter::<f64>(THRESHOLD_PARAM)
        .mandatory()
        .map_err(|e| invalid(THRESHOLD_PARAM, e.to_string()))?;
    let selection = node
        .declare_parameter::<Arc<str>>(SELECTION_PARAM)
        .mandatory()
        .map_err(|e| invalid(SELECTION_PARAM, e.to_string()))?;
    let top_n = node
        .declare_parameter::<i64>(TOP_N_PARAM)
        .mandatory()
        .map_err(|e| invalid(TOP_N_PARAM, e.to_string()))?;
    Ok(Processing {
        config: gate_config(threshold.get(), &selection.get(), top_n.get())?,
        _threshold: threshold,
        _selection: selection,
        _top_n: top_n,
    })
}

/// The validated gate config from the `processing.*` values; an error names
/// the parameter.
pub fn gate_config(
    threshold: f64,
    selection: &str,
    top_n: i64,
) -> Result<GateConfig, ProcessingError> {
    // top_n is checked whatever the selection: an invalid value never starts.
    let top_n = u32::try_from(top_n)
        .ok()
        .filter(|n| *n >= 1)
        .ok_or_else(|| {
            invalid(
                TOP_N_PARAM,
                format!("invalid value {top_n} (expected an integer >= 1)"),
            )
        })?;
    let selection = match selection {
        "all" => Selection::All,
        "best" => Selection::Best,
        "top_n" => Selection::TopN(top_n),
        v => {
            return Err(invalid(
                SELECTION_PARAM,
                format!("invalid value '{v}' (expected all | best | top_n)"),
            ))
        }
    };
    // NaN stays NaN through the cast and is refused by GateConfig::new.
    GateConfig::new(threshold as f32, selection)
        .map_err(|e| invalid(THRESHOLD_PARAM, format!("invalid value {threshold}: {e}")))
}

fn invalid(param: &'static str, reason: String) -> ProcessingError {
    ProcessingError { param, reason }
}

/// An instance left out because its mask is not valid mono8.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Skipped {
    pub instance_id: u32,
    pub error: ConvertError,
}

impl fmt::Display for Skipped {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "instance {}: {}", self.instance_id, self.error)
    }
}

/// One input message through the gate. Header and prompt_name are kept;
/// kept instances keep their id, confidence and original mask image, only
/// `rle` and `bbox` are filled in. An instance whose mask is not valid
/// mono8 is skipped (never gated) and returned in the second value; the
/// rest go through the gate as usual.
pub fn gate_message(
    config: &GateConfig,
    mut msg: SegmentationResult,
) -> (SegmentationResult, Vec<Skipped>) {
    let mut skipped = Vec::new();
    let mut originals = Vec::new();
    let mut instances = Vec::new();
    for orig in std::mem::take(&mut msg.instances) {
        match mask_from_image(&orig.mask) {
            Ok(mask) => {
                instances.push(Instance {
                    instance_id: orig.instance_id,
                    confidence: orig.confidence,
                    mask: mask.clone(),
                    rle: String::new(),
                    bbox: Default::default(),
                });
                originals.push(Some((orig, mask)));
            }
            Err(error) => skipped.push(Skipped {
                instance_id: orig.instance_id,
                error,
            }),
        }
    }

    // The core returns its own instances, not indices: match each kept one
    // back to an unused input instance by (instance_id, confidence, mask),
    // so the original image is passed on.
    for kept in gate(config, instances) {
        let slot = originals.iter_mut().find(|o| {
            o.as_ref().is_some_and(|(orig, mask)| {
                orig.instance_id == kept.instance_id
                    && orig.confidence.to_bits() == kept.confidence.to_bits()
                    && *mask == kept.mask
            })
        });
        if let Some((mut orig, _)) = slot.and_then(Option::take) {
            orig.rle = kept.rle;
            orig.bbox = roi_from_bbox(&kept.bbox);
            msg.instances.push(orig);
        }
    }
    (msg, skipped)
}

/// `skipped: <instance>; <instance>` for a DONE detail; empty when nothing
/// was skipped.
pub fn skipped_detail(skipped: &[Skipped]) -> String {
    if skipped.is_empty() {
        return String::new();
    }
    let items: Vec<String> = skipped.iter().map(ToString::to_string).collect();
    format!("skipped: {}", items.join("; "))
}
