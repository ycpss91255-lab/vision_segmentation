# confidence_gate build/test image: the shared Rust ROS 2 image (ROS 2 Humble,
# Rust 1.85 with rustfmt and clippy, rosidl_generator_rs, colcon cargo
# plugins). It runs as root with no entrypoint; source ROS yourself.
ARG BASE_IMAGE="ghcr.io/ycpss91255-lab/ros_node-rs:main-rust-base"
# hadolint ignore=DL3006
FROM ${BASE_IMAGE} AS devel
