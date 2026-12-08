//! Validated gate parameters.

/// Which of the instances that passed the threshold are output (D38).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Selection {
    /// Every instance at or above the threshold, in input order.
    All,
    /// The single most confident one (ties: smallest `instance_id`).
    Best,
    /// The N most confident, by confidence descending then `instance_id` ascending.
    TopN(u32),
}

impl Selection {
    /// Maximum number of instances output; `None` = no limit (input order kept).
    pub(crate) fn limit(self) -> Option<usize> {
        match self {
            Selection::All => None,
            Selection::Best => Some(1),
            Selection::TopN(n) => Some(n as usize),
        }
    }
}

/// Error validating a [`GateConfig`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ConfigError {
    /// Threshold is NaN or outside `[0, 1]`.
    ThresholdOutOfRange,
    /// `Selection::TopN(0)`.
    ZeroTopN,
}

impl std::fmt::Display for ConfigError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            ConfigError::ThresholdOutOfRange => {
                f.write_str("confidence threshold must be a number in [0, 1]")
            }
            ConfigError::ZeroTopN => f.write_str("top_n must be at least 1, got 0"),
        }
    }
}

impl std::error::Error for ConfigError {}

/// Validated gate parameters. Intentionally no `Default` (D50).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct GateConfig {
    threshold: f32,
    selection: Selection,
}

impl GateConfig {
    /// Validates: threshold in `[0, 1]` (not NaN), `TopN(n)` needs `n >= 1`.
    pub fn new(threshold: f32, selection: Selection) -> Result<Self, ConfigError> {
        // `contains` is false for NaN, so NaN is rejected here too.
        if !(0.0..=1.0).contains(&threshold) {
            return Err(ConfigError::ThresholdOutOfRange);
        }
        if selection == Selection::TopN(0) {
            return Err(ConfigError::ZeroTopN);
        }
        Ok(Self {
            threshold,
            selection,
        })
    }

    /// Instances with `confidence < threshold` are dropped.
    pub fn threshold(&self) -> f32 {
        self.threshold
    }

    /// How many of the passing instances are output.
    pub fn selection(&self) -> Selection {
        self.selection
    }
}
