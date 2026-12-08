//! Node `confidence_gate`: subscribes `~/input/segmentation`, publishes
//! `~/output/gated` (vision_interfaces/SegmentationResult). Each message
//! goes through the core gate (confidence_gate_ros::processing).
//!
//! Topic names, QoS and `processing.*` are mandatory parameters: their
//! values come from config/confidence_gate.param.yaml (or a later layer),
//! never from code. Invalid values stop the start with a non-zero exit
//! naming the parameter.
//!
//! PROVISIONAL (#21): a message holding a mask that is not valid mono8 is
//! dropped whole (nothing published), an error is logged (throttled) and
//! the node keeps running.

use std::process::ExitCode;

use confidence_gate_ros::logging::THROTTLE_PERIOD;
use confidence_gate_ros::processing::{self, gate_message};
use confidence_gate_ros::rclrs::*;
use confidence_gate_ros::{qos, topics};
use ros_env::vision_interfaces::msg::SegmentationResult;

const NODE_NAME: &str = "confidence_gate";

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
    // Scheduler hook, not implemented yet (ros_node-rs doc/node-spec.md,
    // "topic 名稱覆蓋", layer 3; pipeline_scheduler#2): its wiring
    // announcement would replace the port -> topic names resolved here
    // (layers 1-2: param files, -p, -r) at run time and rebuild the
    // publisher and subscription below.
    let input = topics::input(&node, "segmentation")?;
    let output = topics::output(&node, "gated")?;
    let input_qos = qos::input(&node, "segmentation")?;
    let output_qos = qos::output(&node, "gated")?;
    let gate_params = processing::declare(&node)?;
    let config = gate_params.config();

    let logger = node.logger().clone();
    let publisher =
        node.create_publisher::<SegmentationResult>(output.as_str().qos(output_qos.profile()))?;
    // A bad message never stops the node: it is logged (repeats throttled
    // per call site) and the next one is handled.
    let _subscription = node.create_subscription(
        input.as_str().qos(input_qos.profile()),
        move |msg: SegmentationResult| match gate_message(&config, msg) {
            Ok(out) => {
                if let Err(e) = publisher.publish(out) {
                    log_error!(
                        logger.throttle(THROTTLE_PERIOD),
                        "output/gated: publish failed: {e}"
                    );
                }
            }
            Err(e) => log_error!(
                logger.throttle(THROTTLE_PERIOD),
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
