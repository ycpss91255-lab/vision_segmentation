//! gate(): drop confidence < threshold (equal is kept; NaN is dropped), select All/Best/TopN,
//! and fill rle (COCO string) + bbox on every instance returned.
//! Ordering: All keeps input order; Best/TopN sort by confidence descending,
//! ties by instance_id ascending. Empty-mask instances are kept (lead gap #2).

use confidence_gate_core::{gate, BBox, GateConfig, Instance, Mask, Selection};

fn cfg(threshold: f32, selection: Selection) -> GateConfig {
    GateConfig::new(threshold, selection).unwrap()
}

/// 3 wide x 2 high, row-major 0 1 1 / 0 0 1.
/// Known answers: rle counts [2,1,1,2] -> "2111"; bbox (1, 0, 2, 2).
fn mask_3x2() -> Mask {
    Mask::new(3, 2, vec![0, 1, 1, 0, 0, 1]).unwrap()
}

/// Input instance as it arrives from the backend: rle/bbox not yet filled.
fn inst(instance_id: u32, confidence: f32) -> Instance {
    Instance {
        instance_id,
        confidence,
        mask: mask_3x2(),
        rle: String::new(),
        bbox: BBox::default(),
    }
}

fn ids(out: &[Instance]) -> Vec<u32> {
    out.iter().map(|i| i.instance_id).collect()
}

// ---------- first slice ----------

#[test]
fn first_slice_one_instance_above_threshold_passes_with_rle_and_bbox() {
    let out = gate(&cfg(0.5, Selection::All), vec![inst(7, 0.9)]);
    assert_eq!(out.len(), 1);
    let o = &out[0];
    assert_eq!(o.instance_id, 7);
    assert_eq!(o.confidence, 0.9);
    assert_eq!(o.mask, mask_3x2());
    assert_eq!(o.rle, "2111");
    assert_eq!(
        o.bbox,
        BBox {
            x_offset: 1,
            y_offset: 0,
            width: 2,
            height: 2
        }
    );
}

#[test]
fn stale_rle_and_bbox_are_overwritten() {
    let mut i = inst(1, 0.9);
    i.rle = "garbage".to_string();
    i.bbox = BBox {
        x_offset: 9,
        y_offset: 9,
        width: 9,
        height: 9,
    };
    let out = gate(&cfg(0.5, Selection::All), vec![i]);
    assert_eq!(out[0].rle, "2111");
    assert_eq!(
        out[0].bbox,
        BBox {
            x_offset: 1,
            y_offset: 0,
            width: 2,
            height: 2
        }
    );
}

// ---------- threshold ----------

#[test]
fn below_threshold_is_removed() {
    let out = gate(&cfg(0.5, Selection::All), vec![inst(1, 0.49)]);
    assert!(out.is_empty());
}

#[test]
fn equal_to_threshold_is_kept() {
    let out = gate(&cfg(0.5, Selection::All), vec![inst(1, 0.5)]);
    assert_eq!(ids(&out), vec![1]);
}

#[test]
fn nan_confidence_is_removed_without_error() {
    // Lead decision: NaN confidence counts as below threshold (dropped, no error),
    // even with threshold 0 and in every selection mode.
    for sel in [Selection::All, Selection::Best, Selection::TopN(3)] {
        let out = gate(&cfg(0.0, sel), vec![inst(1, f32::NAN), inst(2, 0.6)]);
        assert_eq!(ids(&out), vec![2], "{sel:?}");
    }
}

#[test]
fn threshold_zero_keeps_zero_confidence() {
    let out = gate(&cfg(0.0, Selection::All), vec![inst(1, 0.0)]);
    assert_eq!(ids(&out), vec![1]);
}

#[test]
fn threshold_one_keeps_only_full_confidence() {
    let out = gate(
        &cfg(1.0, Selection::All),
        vec![inst(1, 0.999), inst(2, 1.0)],
    );
    assert_eq!(ids(&out), vec![2]);
}

#[test]
fn empty_input_gives_empty_output() {
    for sel in [Selection::All, Selection::Best, Selection::TopN(3)] {
        assert!(gate(&cfg(0.5, sel), vec![]).is_empty(), "{sel:?}");
    }
}

// ---------- All ----------

#[test]
fn all_keeps_every_passing_instance_in_input_order() {
    let input = vec![inst(3, 0.6), inst(1, 0.2), inst(2, 0.95), inst(4, 0.5)];
    let out = gate(&cfg(0.5, Selection::All), input);
    assert_eq!(ids(&out), vec![3, 2, 4]);
    assert!(out.iter().all(|o| o.rle == "2111"));
}

// ---------- Best ----------

#[test]
fn best_returns_single_most_confident() {
    let input = vec![inst(1, 0.6), inst(2, 0.9), inst(3, 0.7)];
    let out = gate(&cfg(0.5, Selection::Best), input);
    assert_eq!(ids(&out), vec![2]);
    assert_eq!(out[0].rle, "2111");
    assert_eq!(
        out[0].bbox,
        BBox {
            x_offset: 1,
            y_offset: 0,
            width: 2,
            height: 2
        }
    );
}

#[test]
fn best_tie_goes_to_smallest_instance_id() {
    let input = vec![inst(5, 0.8), inst(2, 0.8), inst(9, 0.8)];
    let out = gate(&cfg(0.5, Selection::Best), input);
    assert_eq!(ids(&out), vec![2]);
}

#[test]
fn best_with_nothing_above_threshold_is_empty() {
    let out = gate(&cfg(0.5, Selection::Best), vec![inst(1, 0.1), inst(2, 0.4)]);
    assert!(out.is_empty());
}

#[test]
fn best_ignores_higher_confidence_that_was_filtered() {
    // Threshold applies before selection; nothing to "steal" from below.
    let out = gate(
        &cfg(0.5, Selection::Best),
        vec![inst(1, 0.3), inst(2, 0.55)],
    );
    assert_eq!(ids(&out), vec![2]);
}

// ---------- TopN ----------

#[test]
fn top_n_returns_n_most_confident_descending() {
    let input = vec![inst(1, 0.6), inst(2, 0.9), inst(3, 0.7), inst(4, 0.8)];
    let out = gate(&cfg(0.5, Selection::TopN(2)), input);
    assert_eq!(ids(&out), vec![2, 4]);
}

#[test]
fn top_n_larger_than_count_returns_all_sorted() {
    let input = vec![inst(1, 0.6), inst(2, 0.9), inst(3, 0.7)];
    let out = gate(&cfg(0.5, Selection::TopN(10)), input);
    assert_eq!(ids(&out), vec![2, 3, 1]);
}

#[test]
fn top_n_ties_ordered_by_instance_id() {
    let input = vec![inst(8, 0.7), inst(3, 0.9), inst(5, 0.7), inst(1, 0.7)];
    let out = gate(&cfg(0.5, Selection::TopN(3)), input);
    assert_eq!(ids(&out), vec![3, 1, 5]);
}

#[test]
fn top_n_counts_only_instances_above_threshold() {
    let input = vec![inst(1, 0.2), inst(2, 0.9), inst(3, 0.4)];
    let out = gate(&cfg(0.5, Selection::TopN(2)), input);
    assert_eq!(ids(&out), vec![2]);
}

#[test]
fn top_n_fills_rle_and_bbox_on_every_output() {
    let input = vec![inst(1, 0.6), inst(2, 0.9)];
    let out = gate(&cfg(0.5, Selection::TopN(2)), input);
    for o in &out {
        assert_eq!(o.rle, "2111");
        assert_eq!(
            o.bbox,
            BBox {
                x_offset: 1,
                y_offset: 0,
                width: 2,
                height: 2
            }
        );
    }
}

// ---------- empty masks ----------

#[test]
fn empty_mask_instance_is_kept_with_zero_bbox_and_background_rle() {
    let i = Instance {
        instance_id: 1,
        confidence: 0.9,
        mask: Mask::new(3, 2, vec![0; 6]).unwrap(),
        rle: String::new(),
        bbox: BBox {
            x_offset: 5,
            y_offset: 5,
            width: 5,
            height: 5,
        },
    };
    let out = gate(&cfg(0.5, Selection::All), vec![i]);
    assert_eq!(out.len(), 1);
    assert_eq!(out[0].bbox, BBox::default());
    assert_eq!(out[0].rle, "6"); // counts [6]
}

#[test]
fn zero_sized_mask_instance_does_not_panic() {
    let i = Instance {
        instance_id: 1,
        confidence: 0.9,
        mask: Mask::new(0, 0, vec![]).unwrap(),
        rle: String::new(),
        bbox: BBox::default(),
    };
    let out = gate(&cfg(0.5, Selection::All), vec![i]);
    assert_eq!(out.len(), 1);
    assert_eq!(out[0].bbox, BBox::default());
    assert_eq!(out[0].rle, "0"); // counts [0]
}
