//! Node `confidence_gate`. This version only brings the node up: logging,
//! readiness and a normal exit on SIGINT / SIGTERM. Ports, parameters and
//! the gate itself (confidence_gate_core) are wired in a later step.

use std::process::ExitCode;

use confidence_gate_ros::rclrs::*;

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
    confidence_gate_ros::logging::install(&node)?;
    let mut readiness = confidence_gate_ros::ready::Readiness::begin(&node)?;

    // SIGINT / SIGTERM halt the spin, so the ready file is deleted below.
    confidence_gate_ros::shutdown::halt_on_signals(executor.commands().clone())?;
    readiness.ready()?;

    executor.spin(SpinOptions::default()).first_error()?;
    readiness.finish()?;
    Ok(())
}
