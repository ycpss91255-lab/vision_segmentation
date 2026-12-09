//! Node `confidence_gate`: input port `segmentation`
//! (`~/input/segmentation`), output port `gated` (`~/output/gated`), both
//! vision_interfaces/SegmentationResult. Each message goes through the core
//! gate (confidence_gate_ros::processing).
//!
//! The node is always directed by the pipeline scheduler through the
//! integration package pipeline_scheduler_step (no standalone mode):
//! - ONCE: the input is paired by `header.request_id`; the gated result for
//!   that request is published and DONE reported. Skipped instances (mask
//!   not valid mono8) are named in the DONE detail.
//! - CONTINUOUS: every input is processed from start until stop.
//! - Without a command nothing is published.
//!
//! Topic names, QoS, `processing.*` and `scheduler.*` are mandatory
//! parameters: their values come from config/confidence_gate.param.yaml (or
//! a later layer), never from code. Invalid values stop the start with a
//! non-zero exit naming the parameter. An instance whose mask is not valid
//! mono8 is skipped with a warning; the rest are gated as usual.

use std::process::ExitCode;
use std::sync::{Arc, Mutex};

use confidence_gate_core::GateConfig;
use confidence_gate_ros::logging::THROTTLE_PERIOD;
use confidence_gate_ros::processing::{self, gate_message, skipped_detail};
use confidence_gate_ros::rclrs::*;
use confidence_gate_ros::{qos, topics};
use pipeline_scheduler_step::ros::{ContinuousStart, OutputPort, StepNode, StepRequest};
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
    let input = topics::input(&node, "segmentation")?;
    let output = topics::output(&node, "gated")?;
    let input_qos = qos::input(&node, "segmentation")?;
    let output_qos = qos::output(&node, "gated")?;
    let gate_params = processing::declare(&node)?;
    let config = gate_params.config();

    // scheduler.* parameters; StepCommand / StepStatus / Wiring. The ports
    // go through it, so a Wiring announcement (layer 4) moves them.
    let step = StepNode::new(&node)?;
    let publisher = Arc::new(step.output::<SegmentationResult>(
        "gated",
        output.as_str(),
        output_qos.profile(),
    )?);

    // Request id of the running CONTINUOUS mode, if any.
    let continuous: Arc<Mutex<Option<String>>> = Arc::new(Mutex::new(None));
    {
        let continuous = Arc::clone(&continuous);
        let publisher = Arc::clone(&publisher);
        let logger = node.logger().clone();
        step.paired_input::<SegmentationResult, _, _>(
            "segmentation",
            input.as_str(),
            input_qos.profile(),
            |msg: &SegmentationResult| msg.header.request_id.clone(),
            // Every message; published only while CONTINUOUS runs (a ONCE
            // gets its input through the package).
            move |msg: SegmentationResult| {
                if continuous.lock().unwrap().is_none() {
                    return;
                }
                // Errors in CONTINUOUS are logged, never reported (5.2).
                if let Err(e) = handle(&config, &publisher, &logger, msg) {
                    log_error!(logger.throttle(THROTTLE_PERIOD), "{e}");
                }
            },
        )?;
    }

    {
        let publisher = Arc::clone(&publisher);
        let logger = node.logger().clone();
        step.on_command(move |req: StepRequest| {
            let Some(msg) = req.input::<SegmentationResult>("segmentation") else {
                req.failed("input 'segmentation' missing although paired");
                return;
            };
            match handle(&config, &publisher, &logger, (*msg).clone()) {
                Ok(detail) => req.done_with(&detail),
                Err(e) => req.failed(&e),
            }
        });
    }

    {
        let on_start = Arc::clone(&continuous);
        let on_stop = Arc::clone(&continuous);
        step.on_continuous(
            move |run: ContinuousStart| *on_start.lock().unwrap() = Some(run.request_id),
            move |request_id: &str| {
                let mut c = on_stop.lock().unwrap();
                if c.as_deref() == Some(request_id) {
                    *c = None;
                }
            },
        );
    }

    // SIGINT / SIGTERM halt the spin, so the ready file is deleted below.
    confidence_gate_ros::shutdown::halt_on_signals(executor.commands().clone())?;
    readiness.ready()?;

    executor.spin(SpinOptions::default()).first_error()?;
    readiness.finish()?;
    Ok(())
}

/// Gates one message and publishes it. Skipped instances are logged as
/// warnings; returns the DONE detail naming them (empty when none), or the
/// publish error.
fn handle(
    config: &GateConfig,
    publisher: &OutputPort<SegmentationResult>,
    logger: &Logger,
    msg: SegmentationResult,
) -> Result<String, String> {
    let (out, skipped) = gate_message(config, msg);
    let detail = skipped_detail(&skipped);
    if !detail.is_empty() {
        log_warn!(
            logger.throttle(THROTTLE_PERIOD),
            "input/segmentation: request '{}': {detail}",
            out.header.request_id
        );
    }
    publisher
        .publish(out)
        .map_err(|e| format!("output 'gated': publish failed: {e}"))?;
    Ok(detail)
}
