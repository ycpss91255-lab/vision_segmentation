#!/usr/bin/env bash
set -e
source /opt/vision_interfaces/install/setup.bash --
source /opt/pipeline_scheduler/install/setup.bash --
source "${CONFIDENCE_GATE_SETUP}" --
exec "$@"
