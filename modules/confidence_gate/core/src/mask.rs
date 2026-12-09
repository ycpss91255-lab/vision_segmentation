#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Mask {
    width: u32,
    height: u32,
    data: Vec<u8>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum MaskError {
    DataLengthMismatch { expected: usize, actual: usize },
}

impl std::fmt::Display for MaskError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            MaskError::DataLengthMismatch { expected, actual } => write!(
                f,
                "mask data length mismatch: expected {expected} (width * height), got {actual}"
            ),
        }
    }
}

impl std::error::Error for MaskError {}

impl Mask {
    pub fn new(width: u32, height: u32, data: Vec<u8>) -> Result<Self, MaskError> {
        let expected = (width as usize).saturating_mul(height as usize);
        if data.len() != expected {
            return Err(MaskError::DataLengthMismatch {
                expected,
                actual: data.len(),
            });
        }
        Ok(Self {
            width,
            height,
            data,
        })
    }

    pub fn width(&self) -> u32 {
        self.width
    }

    pub fn height(&self) -> u32 {
        self.height
    }

    pub fn data(&self) -> &[u8] {
        &self.data
    }

    pub(crate) fn is_foreground(&self, x: usize, y: usize) -> bool {
        self.data[y * self.width as usize + x] != 0
    }

    pub(crate) fn foreground_pixels(&self) -> impl Iterator<Item = (u32, u32)> + '_ {
        let w = self.width as usize;
        self.data
            .iter()
            .enumerate()
            .filter(|&(_, &v)| v != 0)
            .map(move |(idx, _)| ((idx % w) as u32, (idx / w) as u32))
    }
}
