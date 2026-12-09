//! Node `confidence_gate`: input port `segmentation`
//! (`~/input/segmentation`), output port `gated` (`~/output/gated`), both
//! vision_interfaces/SegmentationResult. Each message goes through the core
//! gate (confidence_gate_ros::processing).
//!
//! The node is always directed by the pipeline scheduler through the
//! integration package pipeline_scheduler_step (no standalone mode). The
//! package filters commands by step, keeps ONCE and CONTINUOUS apart and
//! reports STARTED / DONE / FAILED (pipeline_scheduler doc/contract.md,
//! 5.2); this node only gates and publishes:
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
use std::sync::{Arc, Mutex, MutexGuard};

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

    let continuous = Arc::new(ContinuousRun::default());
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
                if !continuous.is_running() {
                    return;
                }
                // Errors in CONTINUOUS are logged, never reported (contract 5.2).
                if let Err(e) = gate_and_publish(&config, &publisher, &logger, msg) {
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
            // An empty detail reports a plain DONE (contract 5.2).
            match gate_and_publish(&config, &publisher, &logger, (*msg).clone()) {
                Ok(detail) => req.done_with(&detail),
                Err(e) => req.failed(&e),
            }
        });
    }

    {
        let on_start = Arc::clone(&continuous);
        let on_stop = Arc::clone(&continuous);
        step.on_continuous(
            move |run: ContinuousStart| on_start.start(run.request_id),
            move |request_id: &str| on_stop.stop(request_id),
        );
    }

    // SIGINT / SIGTERM halt the spin, so the ready file is deleted below.
    confidence_gate_ros::shutdown::halt_on_signals(executor.commands().clone())?;
    readiness.ready()?;

    executor.spin(SpinOptions::default()).first_error()?;
    readiness.finish()?;
    Ok(())
}

/// The running CONTINUOUS mode, if any: the request id that started it.
/// The package calls `stop(old)` before `start(new)`, so at most one runs.
#[derive(Default)]
struct ContinuousRun(Mutex<Option<String>>);

impl ContinuousRun {
    fn start(&self, request_id: String) {
        *self.lock() = Some(request_id);
    }

    /// Ends the run only if `request_id` is the one running.
    fn stop(&self, request_id: &str) {
        let mut running = self.lock();
        if running.as_deref() == Some(request_id) {
            *running = None;
        }
    }

    fn is_running(&self) -> bool {
        self.lock().is_some()
    }

    // No code panics while holding the lock; recover the value anyway.
    fn lock(&self) -> MutexGuard<'_, Option<String>> {
        self.0.lock().unwrap_or_else(|e| e.into_inner())
    }
}

/// Gates one message and publishes it. Skipped instances are logged as
/// warnings; returns the DONE detail naming them (empty when none), or the
/// publish error.
fn gate_and_publish(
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
