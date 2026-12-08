//! ROS 2 adapter around `confidence_gate_core`, built on rclrs. Needs a sourced ROS
//! environment (ROS_DISTRO, AMENT_PREFIX_PATH) to build.

pub use confidence_gate_core;
pub use rclrs;

pub mod convert;
pub mod logging;
pub mod params;
pub mod processing;
pub mod qos;
pub mod ready;
pub mod shutdown;
pub mod topics;
