# vision_manager is the single scheduler; processing modules are containers in a pool

The vision system needs processing before the output leaves it: image
preprocessing before the backend, post-processing after it, and depth
vision (mask × depth → 3D) at the end. Some of these steps run in series,
some can run in parallel (for example rectify colour while filtering
depth).

We considered giving preprocessing its own scheduler repo
(`vision_preprocess`) that decides series / parallel inside preprocessing,
with `vision_manager` scheduling the stages around it. That puts two
schedulers in one chain: both would own timing, synchronisation and error
handling, and the boundary between "preprocessing order" and "chain order"
has no natural place to sit.

Decision: **`vision_manager` is the only scheduler.** It owns the whole
chain — which backend runs and which modules run before and after it, in
series or in parallel. Each processing step is a **container image**:

- Third-party and wrapped modules (ROS-provided, vendor, mainstream open
  source, state-of-the-art) live as one Dockerfile per module in
  [`vision_modules`](https://github.com/ycpss91255-lab/vision_modules),
  the module pool. The former `vision_preprocess` repo was renamed to it.
- Modules with our own code, tests and CI keep their own repos
  ([`seggpt`](https://github.com/ycpss91255-lab/seggpt),
  [`vision_depth`](https://github.com/ycpss91255-lab/vision_depth)).
  To the manager their images are schedulable units like any pool entry.
- [`vision_system`](https://github.com/ycpss91255-lab/vision_system) pins
  the image version of every unit.

No middle layer sits between the manager and the backend for now: the
only producer of backend input is the SAM-style visual prompt.

## Consequences

- A new processing step is a new module image plus a chain-config change
  in the manager, never a new scheduler.
- The manager needs a module contract (inputs, outputs, rate, sync key) so
  that pool images, `seggpt` and `vision_depth` plug in the same way.
  That contract is not designed yet.
- One container per module means steps talk across process boundaries.
  ROS 2 intra-process zero-copy (composable nodes in one container) and
  Isaac ROS NITROS GPU zero-copy are not available between containers;
  latency must be measured before the chain config is fixed.

## Open questions

- Chain config format: a declarative DAG (series / parallel / fan-in) the
  manager reads at startup, or launch-file composition.
- Two rhythms: preprocessing can follow the camera stream (e.g. 30 Hz)
  while inference is request-driven. Does the manager pull the latest
  preprocessed frame, or run preprocessing per request?
- Whether `vision_depth`'s 3D results go on the
  `SegmentFromReference` wire. The current contract keeps depth and
  geometry out of it.
