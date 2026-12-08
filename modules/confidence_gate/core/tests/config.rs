//! GateConfig validation: threshold in [0, 1] (not NaN), TopN(0) rejected.
//! No defaults are tested here on purpose: defaults live only in param.yaml (D50).

use confidence_gate_core::{ConfigError, GateConfig, Selection};

#[test]
fn accepts_threshold_bounds_inclusive() {
    let lo = GateConfig::new(0.0, Selection::All).unwrap();
    assert_eq!(lo.threshold(), 0.0);
    assert_eq!(lo.selection(), Selection::All);
    let hi = GateConfig::new(1.0, Selection::Best).unwrap();
    assert_eq!(hi.threshold(), 1.0);
    assert_eq!(hi.selection(), Selection::Best);
}

#[test]
fn accepts_top_n_one() {
    let c = GateConfig::new(0.5, Selection::TopN(1)).unwrap();
    assert_eq!(c.selection(), Selection::TopN(1));
}

#[test]
fn rejects_negative_threshold() {
    assert_eq!(
        GateConfig::new(-0.01, Selection::All),
        Err(ConfigError::ThresholdOutOfRange)
    );
}

#[test]
fn rejects_threshold_above_one() {
    assert_eq!(
        GateConfig::new(1.01, Selection::All),
        Err(ConfigError::ThresholdOutOfRange)
    );
}

#[test]
fn rejects_nan_threshold() {
    assert_eq!(
        GateConfig::new(f32::NAN, Selection::All),
        Err(ConfigError::ThresholdOutOfRange)
    );
}

#[test]
fn rejects_infinite_threshold() {
    assert_eq!(
        GateConfig::new(f32::INFINITY, Selection::All),
        Err(ConfigError::ThresholdOutOfRange)
    );
    assert_eq!(
        GateConfig::new(f32::NEG_INFINITY, Selection::All),
        Err(ConfigError::ThresholdOutOfRange)
    );
}

#[test]
fn rejects_top_n_zero() {
    assert_eq!(
        GateConfig::new(0.5, Selection::TopN(0)),
        Err(ConfigError::ZeroTopN)
    );
}
