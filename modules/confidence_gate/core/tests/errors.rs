//! MaskError and ConfigError implement Display + std::error::Error, so callers
//! (e.g. the ROS outer crate) can use `?` into `Box<dyn Error>` and log them.
//! Message wording is free; tests only require the key information.

use std::error::Error;

use confidence_gate_core::{ConfigError, GateConfig, Mask, MaskError, Selection};

fn assert_error<E: Error + Send + Sync + 'static>() {}

fn lower(e: &dyn std::fmt::Display) -> String {
    e.to_string().to_lowercase()
}

#[test]
fn error_types_implement_std_error() {
    assert_error::<MaskError>();
    assert_error::<ConfigError>();
}

#[test]
fn mask_error_message_contains_expected_and_actual() {
    // Distinctive numbers so they cannot appear by accident.
    let e = MaskError::DataLengthMismatch {
        expected: 12,
        actual: 7,
    };
    let msg = e.to_string();
    assert!(msg.contains("12"), "missing expected length: {msg:?}");
    assert!(msg.contains('7'), "missing actual length: {msg:?}");
}

#[test]
fn threshold_error_message_explains_range() {
    let msg = lower(&ConfigError::ThresholdOutOfRange);
    assert!(msg.contains("threshold"), "{msg:?}");
    assert!(
        msg.contains('0') && msg.contains('1'),
        "missing valid range [0, 1]: {msg:?}"
    );
}

#[test]
fn zero_top_n_error_message_explains_problem() {
    let msg = lower(&ConfigError::ZeroTopN);
    assert!(msg.contains("top"), "{msg:?}");
    assert!(msg.contains('0'), "{msg:?}");
}

#[test]
fn config_error_messages_are_distinct() {
    assert_ne!(
        ConfigError::ThresholdOutOfRange.to_string(),
        ConfigError::ZeroTopN.to_string()
    );
}

#[test]
fn mask_new_error_converts_to_boxed_error() {
    fn build() -> Result<Mask, Box<dyn Error>> {
        Ok(Mask::new(4, 3, vec![0; 7])?)
    }
    let e = build().unwrap_err();
    let msg = e.to_string();
    assert!(msg.contains("12") && msg.contains('7'), "{msg:?}");
    assert!(e.downcast_ref::<MaskError>().is_some());
}

#[test]
fn gate_config_error_converts_to_boxed_error() {
    fn build() -> Result<GateConfig, Box<dyn Error>> {
        Ok(GateConfig::new(0.5, Selection::TopN(0))?)
    }
    let e = build().unwrap_err();
    assert_eq!(
        e.downcast_ref::<ConfigError>(),
        Some(&ConfigError::ZeroTopN)
    );
}
