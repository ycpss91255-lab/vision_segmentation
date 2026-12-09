//! confidence_gate_ros::logging forwards `log` records to the node's ROS logger
//! (ros_node-rs doc/node-spec.md, "log"). Level mapping:
//! trace/debug -> DEBUG, info -> INFO, warn -> WARN, error -> ERROR.

use confidence_gate_ros::logging::severity;
use confidence_gate_ros::rclrs::LogSeverity;
use log::Level;

#[test]
fn log_levels_map_to_ros_severities() {
    let table = [
        (Level::Trace, LogSeverity::Debug),
        (Level::Debug, LogSeverity::Debug),
        (Level::Info, LogSeverity::Info),
        (Level::Warn, LogSeverity::Warn),
        (Level::Error, LogSeverity::Error),
    ];
    for (level, want) in table {
        assert_eq!(severity(level), want, "log level {level}");
    }
}
