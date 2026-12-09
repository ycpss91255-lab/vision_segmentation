ARG BASE_IMAGE="ghcr.io/ycpss91255-lab/ros_node-rs:main-rust-base"
ARG TEST_TOOLS_IMAGE="ghcr.io/ycpss91255-lab/test-tools:v0.43.0-rc9"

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

FROM devel AS devel-test
COPY --from=test-tools-stage /opt/bats /opt/bats
COPY --from=test-tools-stage /usr/lib/bats /usr/lib/bats
RUN ln -sf /opt/bats/bin/bats /usr/local/bin/bats
ENV BATS_LIB_PATH="/usr/lib/bats"
