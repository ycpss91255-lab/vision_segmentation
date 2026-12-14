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
    let node = executor.create_node(
        NODE_NAME.arguments(confidence_gate_ros::params::cli_param_args(std::env::args())),
    )?;
    confidence_gate_ros::logging::install(&node)?;
    let mut readiness = confidence_gate_ros::ready::Readiness::begin(&node)?;

    let input = topics::input(&node, "segmentation")?;
    let output = topics::output(&node, "gated")?;
    let input_qos = qos::input(&node, "segmentation")?;
    let output_qos = qos::output(&node, "gated")?;
    let gate_params = processing::declare(&node)?;
    let config = gate_params.config();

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
            move |msg: SegmentationResult| {
                if !continuous.is_running() {
                    return;
                }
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
                req.failed("input 'segmentation' unavailable: skipped by scheduler or missing");
                return;
            };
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

    confidence_gate_ros::shutdown::halt_on_signals(executor.commands().clone())?;
    readiness.ready()?;

    executor.spin(SpinOptions::default()).first_error()?;
    readiness.finish()?;
    Ok(())
}

#[derive(Default)]
struct ContinuousRun(Mutex<Option<String>>);

impl ContinuousRun {
    fn start(&self, request_id: String) {
        *self.lock() = Some(request_id);
    }

    fn stop(&self, request_id: &str) {
        let mut running = self.lock();
        if running.as_deref() == Some(request_id) {
            *running = None;
        }
    }

    fn is_running(&self) -> bool {
        self.lock().is_some()
    }

    fn lock(&self) -> MutexGuard<'_, Option<String>> {
        self.0.lock().unwrap_or_else(|e| e.into_inner())
    }
}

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
