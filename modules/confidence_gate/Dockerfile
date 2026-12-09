# confidence_gate build/test image: the shared Rust ROS 2 image (ROS 2 Humble,
# Rust 1.85 with rustfmt and clippy, rosidl_generator_rs, colcon cargo
# plugins). It runs as root with no entrypoint; source ROS yourself.
ARG BASE_IMAGE="ghcr.io/ycpss91255-lab/ros_node-rs:main-rust-base"
# bats for the node specs (devel-test stage), from the test-tools image of the
# repo's .base version; the module justfile passes the exact tag.
ARG TEST_TOOLS_IMAGE="ghcr.io/ycpss91255-lab/test-tools:v0.43.0-rc9"

# hadolint ignore=DL3006
FROM ${BASE_IMAGE} AS devel
# vision_interfaces at a fixed tag, built from source with colcon so
# rosidl_generator_rs generates its Rust crate (ros_node-rs README, 自訂訊息).
# Source /opt/vision_interfaces/install/setup.bash after ROS: ros-env then
# exposes it as `ros_env::vision_interfaces`.
ARG VISION_INTERFACES_TAG="v0.1.0"
SHELL ["/bin/bash", "-o", "pipefail", "-c"]
RUN git clone --branch "${VISION_INTERFACES_TAG}" --depth 1 \
        https://github.com/ycpss91255-lab/vision_interfaces.git \
        /opt/vision_interfaces/src/vision_interfaces \
    && cd /opt/vision_interfaces \
    && source /opt/ros/humble/setup.bash \
    && colcon build --base-paths src --packages-select vision_interfaces \
        --install-base install --merge-install \
    && rm -rf build log src
ENV VISION_INTERFACES_SETUP=/opt/vision_interfaces/install/setup.bash
# pipeline_scheduler_msgs (StepCommand / StepStatus / Wiring) at a fixed tag,
# the same way, for the integration package pipeline_scheduler_step (Cargo
# git dependency at the same tag). Until ros_node-rs#9 (interfaces.repos).
ARG PIPELINE_SCHEDULER_TAG="v0.1.1"
RUN git clone --branch "${PIPELINE_SCHEDULER_TAG}" --depth 1 \
        https://github.com/ycpss91255-lab/pipeline_scheduler.git \
        /opt/pipeline_scheduler/src/pipeline_scheduler \
    && cd /opt/pipeline_scheduler \
    && source /opt/ros/humble/setup.bash \
    && colcon build --base-paths src/pipeline_scheduler/pipeline_scheduler_msgs \
        --packages-select pipeline_scheduler_msgs \
        --install-base install --merge-install \
    && rm -rf build log src
ENV PIPELINE_SCHEDULER_SETUP=/opt/pipeline_scheduler/install/setup.bash

# hadolint ignore=DL3006
FROM ${TEST_TOOLS_IMAGE} AS test-tools-stage

# Node specs (modules/confidence_gate/test/bats/node): devel + bats.
FROM devel AS devel-test
COPY --from=test-tools-stage /opt/bats /opt/bats
COPY --from=test-tools-stage /usr/lib/bats /usr/lib/bats
RUN ln -sf /opt/bats/bin/bats /usr/local/bin/bats
ENV BATS_LIB_PATH="/usr/lib/bats"
