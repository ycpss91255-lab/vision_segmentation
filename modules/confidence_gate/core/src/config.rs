#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Selection {
    All,
    Best,
    TopN(u32),
}

impl Selection {
    pub(crate) fn limit(self) -> Option<usize> {
        match self {
            Selection::All => None,
            Selection::Best => Some(1),
            Selection::TopN(n) => Some(n as usize),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ConfigError {
    ThresholdOutOfRange,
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

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct GateConfig {
    threshold: f32,
    selection: Selection,
}

impl GateConfig {
    pub fn new(threshold: f32, selection: Selection) -> Result<Self, ConfigError> {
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

    pub fn threshold(&self) -> f32 {
        self.threshold
    }

    pub fn selection(&self) -> Selection {
        self.selection
    }
}
