ARG BASE_IMAGE="ghcr.io/ycpss91255-lab/ros_node-rs:main-rust-base"
ARG TEST_TOOLS_IMAGE="ghcr.io/ycpss91255-lab/test-tools:v0.43.0-rc9"
ARG RUNTIME_IMAGE="ros:humble-ros-core"

# hadolint ignore=DL3006
FROM ${BASE_IMAGE} AS devel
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
ARG PIPELINE_SCHEDULER_TAG="v0.2.0-rc2"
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

FROM devel AS devel-test
COPY --from=test-tools-stage /opt/bats /opt/bats
COPY --from=test-tools-stage /usr/lib/bats /usr/lib/bats
RUN ln -sf /opt/bats/bin/bats /usr/local/bin/bats
ENV BATS_LIB_PATH="/usr/lib/bats"

FROM devel AS builder
COPY core/ /opt/confidence_gate/src/core/
COPY ros/ /opt/confidence_gate/src/ros/
COPY config/ /opt/confidence_gate/src/config/
COPY schema/ /opt/confidence_gate/src/schema/
COPY launch/ /opt/confidence_gate/src/launch/
COPY Cargo.toml Cargo.lock /opt/confidence_gate/src/
RUN cd /opt/confidence_gate \
    && source /opt/ros/humble/setup.bash \
    && source "${VISION_INTERFACES_SETUP}" \
    && source "${PIPELINE_SCHEDULER_SETUP}" \
    && colcon build --base-paths src --packages-up-to confidence_gate_ros \
        --install-base install --merge-install --cargo-args --release \
    && rm -rf install/share/confidence_gate_ros/rust

RUN awk '/^pub mod / {print $3}' /opt/confidence_gate/build/*/release/build/ros-env-*/out/interfaces.rs | sort -u > /ros-env-packages

# hadolint ignore=DL3006
FROM ${RUNTIME_IMAGE} AS runtime
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        ros-humble-rosbag2-interfaces \
        ros-humble-tf2-msgs \
    && rm -rf /var/lib/apt/lists/*
COPY --from=builder /opt/vision_interfaces/install /opt/vision_interfaces/install
COPY --from=builder /opt/pipeline_scheduler/install /opt/pipeline_scheduler/install
COPY --from=builder /opt/confidence_gate/install /opt/confidence_gate/install
ENV CONFIDENCE_GATE_SETUP=/opt/confidence_gate/install/setup.bash

COPY --chmod=0755 script/entrypoint.sh /entrypoint.sh
ENTRYPOINT ["/entrypoint.sh"]
CMD ["bash"]

FROM runtime AS runtime-test
COPY --from=test-tools-stage /opt/bats /opt/bats
COPY --from=test-tools-stage /usr/lib/bats /usr/lib/bats
RUN ln -sf /opt/bats/bin/bats /usr/local/bin/bats
ENV BATS_LIB_PATH="/usr/lib/bats"
COPY test/bats/runtime/ /runtime_test/
COPY --from=builder /ros-env-packages /runtime_test/
RUN bats --print-output-on-failure /runtime_test/
