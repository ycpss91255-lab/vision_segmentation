#!/usr/bin/env bash
set -e
source "$CONFIDENCE_GATE_SETUP"
timeout --kill-after=2 45 python3 -s - <<'PY'
import json
import subprocess
from pathlib import Path
from time import monotonic

import rclpy
from ament_index_python.packages import get_package_share_path
from pipeline_scheduler_msgs.msg import StepCommand, StepStatus
from rosidl_runtime_py.set_message import set_message_fields
from vision_interfaces.msg import SegmentationResult


def read(name):
    return json.loads(Path("example", name + ".json").read_text())


def instance(item):
    box = item.bbox
    return dict(instance_id=item.instance_id, confidence=item.confidence, rle=item.rle,
                bbox=[box.x_offset, box.y_offset, box.width, box.height, box.do_rectify])


def collect():
    commands = read("commands")
    results = {case: dict(request_id=c["request_id"], gated=[], step_status=[])
               for case, c in commands.items()}
    by_id = {r["request_id"]: r for r in results.values()}
    states = {getattr(StepStatus, s): s for s in ("STARTED", "DONE", "FAILED", "TIMEOUT", "SKIPPED")}

    def status(msg):
        by_id[msg.request_id]["step_status"].append(
            dict(state=states.get(msg.state, msg.state), detail=msg.detail))

    def gated(msg):
        by_id[msg.header.request_id]["gated"].append(
            dict(instances=list(map(instance, msg.instances))))

    node = rclpy.create_node("pipeline_scheduler", namespace="/vision")
    command = node.create_publisher(StepCommand, "~/step_command", 10)
    data = node.create_publisher(SegmentationResult, "/confidence_gate/input/segmentation", 10)
    statuses = node.create_subscription(StepStatus, "~/step_status", status, 10)
    outputs = node.create_subscription(SegmentationResult, "/confidence_gate/output/gated", gated, 10)

    def spin_until(ready, seconds):
        end = monotonic() + seconds
        while not ready() and monotonic() < end:
            rclpy.spin_once(node, timeout_sec=0.05)

    def connected():
        return (command.get_subscription_count() and data.get_subscription_count()
                and node.count_publishers(statuses.topic_name)
                and node.count_publishers(outputs.topic_name))

    spin_until(connected, 20)
    if not connected():
        raise TimeoutError("等待 confidence_gate 連線逾時")
    for case in ("once", "skipped"):
        msg = StepCommand()
        set_message_fields(msg, commands[case])
        command.publish(msg)
        history = results[case]["step_status"]
        if case == "once":
            spin_until(lambda: history, 2)
            segmentation = SegmentationResult()
            set_message_fields(segmentation, read("segmentation"))
            data.publish(segmentation)
        spin_until(lambda: len(history) >= 2, msg.timeout_ms / 1000 + 1)
    spin_until(lambda: False, 0.5)
    return results


config = get_package_share_path("confidence_gate_ros") / "config/confidence_gate.param.yaml"
args = ["timeout", "--kill-after=2", "40", "ros2", "run", "confidence_gate_ros",
        "confidence_gate", "--ros-args", "--params-file", str(config)]
for name, value in read("params").items():
    args.extend(["-p", f"{name}:={json.dumps(value)}"])

with subprocess.Popen(args, stdout=subprocess.DEVNULL) as gate:
    try:
        rclpy.init()
        Path("/tmp/actual.json").write_text(json.dumps(collect()))
        rclpy.shutdown()
        if gate.poll() is not None:
            raise RuntimeError("confidence_gate 提早結束")
    finally:
        gate.terminate()
PY
sh /e2e/compare.sh /expected.json /tmp/actual.json
