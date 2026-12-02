# Prior art: managing backend models and the processing chain

Survey done 2026-12 before implementing the scheduler of
[ADR-0005](../docs/adr/0005-manager-is-the-single-scheduler.md). Question
asked: is there a ready-made framework that manages backend models and
schedules preprocessing / post-processing / depth around them, which we
could adopt instead of building `vision_manager`?

**Conclusion: none fits as-is.** Keep building `vision_manager`; borrow the
"blocks + model manager" design from Roboflow Inference and the DAG idea
from Triton ensembles. Preprocessing and depth are mostly covered by
existing components, collected in
[`vision_modules`](https://github.com/ycpss91255-lab/vision_modules) and
glued in [`vision_depth`](https://github.com/ycpss91255-lab/vision_depth).

## Frameworks that manage models and a pipeline

| Candidate | What it offers | Why not adopted as-is |
|---|---|---|
| [Isaac ROS DNN Inference](https://nvidia-isaac-ros.github.io/repositories_and_packages/isaac_ros_dnn_inference/index.html) | ROS 2 graph: DNN image encoder (preprocessing to tensors) → TensorRT or Triton node → decoder; GPU zero-copy between nodes (NITROS). | Models must be exported to ONNX / TensorRT. Triton expects tensors in and out, so encoder and decoder must be written for SegGPT. |
| [Isaac ROS Segment Anything](https://nvidia-isaac-ros.github.io/repositories_and_packages/isaac_ros_image_segmentation/isaac_ros_segment_anything/index.html) | SAM / MobileSAM via ONNX + Triton, prompted by points or boxes. | Prompt type differs: SegGPT takes reference image + mask. |
| [Triton model ensembles](https://docs.nvidia.com/deeplearning/triton-inference-server/user-guide/docs/tutorials/Conceptual_Guide/Part_5-Model_Ensembles/README.html) | Pipeline as a DAG; pre- / post-processing as [Python backend models](https://docs.nvidia.com/deeplearning/sdk/triton-inference-server-guide/docs/python_backend/examples/preprocessing/README.html). | Python backend stub must match the container's Python; Jetson support for the Python backend is not documented. PyTorch runtime is not available on Jetson ([DeepStream nvinferserver](https://docs.nvidia.com/metropolis/deepstream/9.0/text/DS_plugin_gst-nvinferserver.html)). Triton is now branded NVIDIA Dynamo Triton. |
| [Roboflow Inference](https://inference.roboflow.com/workflows/blocks/) | Workflows built from blocks; a ModelManager loads / unloads models, and the [execution engine](https://docs.roboflow.com/workflows/developer-guide/developer-guide/execution-engine-changelog) pre-loads models and reloads evicted ones lazily. Closest to what `vision_manager` does. | Not ROS; SegGPT would be a custom block; enterprise parts are under a separate licence. |

## Ideas to borrow

- **Model manager with load / evict / lazy reload** (Roboflow): backends
  behind `BackendInterface` can follow the same lifecycle.
- **Chain as a DAG** (Triton ensemble, Roboflow workflows): series and
  parallel steps declared in config, not hard-coded.
- **Encoder / inference / decoder split** (Isaac ROS): matches our
  preprocess → backend → post-process stages.

## Message types

- [`vision_msgs`](https://index.ros.org/p/vision_msgs) is an existing ROS
  package; its `Detection2D` has no mask field and its README recommends
  `sensor_msgs/Image` + `LabelInfo` for segmentation. Our interface
  package must not be named `vision_msgs`: it becomes
  `vision_manager_msgs`.
