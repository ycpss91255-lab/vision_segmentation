//! Pure-Rust core of the confidence gate (issue #21; D9: no ROS imports).
//!
//! Sits after the segmentation backend: [`gate`] drops instances whose
//! confidence is below a threshold, keeps All / Best / TopN of the rest
//! ([`Selection`], D38), and fills each kept instance's COCO RLE string and
//! bounding box.
//!
//! No parameter defaults live here (D50): defaults belong only in
//! `config/<node>.param.yaml`, so [`GateConfig`] deliberately has no `Default`.

mod bbox;
mod config;
mod gate;
mod mask;
mod rle;

pub use bbox::{bbox, BBox};
pub use config::{ConfigError, GateConfig, Selection};
pub use gate::{gate, Instance};
pub use mask::{Mask, MaskError};
pub use rle::{encode_rle, rle_to_coco_string, Rle};
