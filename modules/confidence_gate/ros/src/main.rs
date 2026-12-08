//! Node `confidence_gate`: subscribes `~/input/segmentation`, publishes
//! `~/output/gated` (vision_interfaces/SegmentationResult). Each message
//! goes through the core gate (threshold, selection) and every kept
//! instance gets a fresh `rle` and `bbox`; header, prompt_name and the
//! kept instances' id, confidence and mask are passed on unchanged.
//!
//! Topic names, QoS and `processing.*` are mandatory parameters: their
//! values come from config/confidence_gate.param.yaml (or a later layer),
//! never from code. Invalid values stop the start with a non-zero exit
//! naming the parameter.
//!
//! PROVISIONAL (#21): a message holding a mask that is not valid mono8 is
//! dropped whole (nothing published), an error is logged and the node
//! keeps running.

use std::process::ExitCode;
use std::sync::Arc;
use std::time::Duration;

use confidence_gate_core::{gate, GateConfig, Instance, Selection};
use confidence_gate_ros::confidence_gate_core;
use confidence_gate_ros::convert::{mask_from_image, roi_from_bbox, ConvertError};
use confidence_gate_ros::rclrs::*;
use ros_env::vision_interfaces::msg::SegmentationResult;

const NODE_NAME: &str = "confidence_gate";
const THRESHOLD_PARAM: &str = "processing.confidence_threshold";
const SELECTION_PARAM: &str = "processing.selection";
const TOP_N_PARAM: &str = "processing.top_n";

fn main() -> ExitCode {
    match run() {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("{NODE_NAME}: {e}");
            ExitCode::FAILURE
        }
    }
}

fn run() -> Result<(), Box<dyn std::error::Error>> {
    let context = Context::default_from_env()?;
    let mut executor = context.create_basic_executor();
    // `-p` beats both param files (repo < deployment < -p).
    let node = executor.create_node(
        NODE_NAME.arguments(confidence_gate_ros::params::cli_param_args(std::env::args())),
    )?;
    // The core's `log` records go to this node's ROS logger (rosout).
    confidence_gate_ros::logging::install(&node)?;
    // An old ready file goes now; a new one only once initialisation is done.
    let mut readiness = confidence_gate_ros::ready::Readiness::begin(&node)?;

    // Every handle stays alive until spin returns: rclrs undeclares a
    // parameter when its handle is dropped.
    //
    // Scheduler hook (node-spec "topic 名稱覆蓋", layer 3; not implemented):
    // the wiring announcement of pipeline_scheduler would rewrite these
    // port -> topic names at run time and rebuild the endpoints below.
    let input = confidence_gate_ros::topics::input(&node, "segmentation")?;
    let output = confidence_gate_ros::topics::output(&node, "gated")?;
    let input_qos = confidence_gate_ros::qos::input(&node, "segmentation")?;
    let output_qos = confidence_gate_ros::qos::output(&node, "gated")?;
    let threshold = node
        .declare_parameter::<f64>(THRESHOLD_PARAM)
        .mandatory()
        .map_err(|e| format!("parameter '{THRESHOLD_PARAM}': {e}"))?;
    let selection = node
        .declare_parameter::<Arc<str>>(SELECTION_PARAM)
        .mandatory()
        .map_err(|e| format!("parameter '{SELECTION_PARAM}': {e}"))?;
    let top_n = node
        .declare_parameter::<i64>(TOP_N_PARAM)
        .mandatory()
        .map_err(|e| format!("parameter '{TOP_N_PARAM}': {e}"))?;
    let config = gate_config(threshold.get(), &selection.get(), top_n.get())?;

    let logger = node.logger().clone();
    let publisher =
        node.create_publisher::<SegmentationResult>(output.as_str().qos(output_qos.profile()))?;
    let _subscription = node.create_subscription(
        input.as_str().qos(input_qos.profile()),
        move |msg: SegmentationResult| match process(&config, msg) {
            Ok(out) => {
                if let Err(e) = publisher.publish(out) {
                    // A failed message must not stop the node; repeats are throttled.
                    log_error!(
                        logger.throttle(Duration::from_secs(1)),
                        "output/gated: publish failed: {e}"
                    );
                }
            }
            Err(e) => log_error!(
                logger.throttle(Duration::from_secs(1)),
                "input/segmentation: message dropped: {e}"
            ),
        },
    )?;

    // SIGINT / SIGTERM halt the spin, so the ready file is deleted below.
    confidence_gate_ros::shutdown::halt_on_signals(executor.commands().clone())?;
    readiness.ready()?;

    executor.spin(SpinOptions::default()).first_error()?;
    readiness.finish()?;
    Ok(())
}

/// The validated gate config from the `processing.*` values; an error names
/// the parameter.
fn gate_config(threshold: f64, selection: &str, top_n: i64) -> Result<GateConfig, String> {
    let invalid = |param: &str, reason: String| format!("parameter '{param}': {reason}");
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
    GateConfig::new(threshold as f32, selection)
        .map_err(|e| invalid(THRESHOLD_PARAM, format!("invalid value {threshold}: {e}")))
}

/// One input message through the gate. Kept instances keep their original
/// mask image; only `rle` and `bbox` are filled in.
fn process(
    config: &GateConfig,
    mut msg: SegmentationResult,
) -> Result<SegmentationResult, ConvertError> {
    let instances = msg
        .instances
        .iter()
        .map(|i| {
            Ok(Instance {
                instance_id: i.instance_id,
                confidence: i.confidence,
                mask: mask_from_image(&i.mask)?,
                rle: String::new(),
                bbox: Default::default(),
            })
        })
        .collect::<Result<Vec<_>, ConvertError>>()?;

    // Match each kept instance back to an unused input instance by
    // (instance_id, confidence, mask), so the original image is passed on.
    let mut originals: Vec<Option<_>> = std::mem::take(&mut msg.instances)
        .into_iter()
        .zip(instances.iter().map(|i| i.mask.clone()))
        .map(Some)
        .collect();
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
    Ok(msg)
}
