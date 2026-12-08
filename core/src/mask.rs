//! Binary segmentation mask.

/// Binary mask, row-major, `data.len() == width * height`; non-zero = foreground.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Mask {
    width: u32,
    height: u32,
    data: Vec<u8>,
}

/// Error building a [`Mask`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum MaskError {
    /// `data.len()` does not equal `width * height`.
    DataLengthMismatch { expected: usize, actual: usize },
}

impl Mask {
    /// Builds a mask, rejecting data whose length is not `width * height`.
    /// Never panics, even when `width * height` overflows.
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

    /// Width in pixels.
    pub fn width(&self) -> u32 {
        self.width
    }

    /// Height in pixels.
    pub fn height(&self) -> u32 {
        self.height
    }

    /// Row-major pixel data.
    pub fn data(&self) -> &[u8] {
        &self.data
    }

    /// Whether pixel `(x, y)` is foreground. Caller keeps `x < width, y < height`.
    pub(crate) fn is_foreground(&self, x: usize, y: usize) -> bool {
        self.data[y * self.width as usize + x] != 0
    }

    /// `(x, y)` of every foreground pixel, in row-major order.
    pub(crate) fn foreground_pixels(&self) -> impl Iterator<Item = (u32, u32)> + '_ {
        // An empty `data` (width or height 0) yields nothing, so no division by zero.
        let w = self.width as usize;
        self.data
            .iter()
            .enumerate()
            .filter(|&(_, &v)| v != 0)
            .map(move |(idx, _)| ((idx % w) as u32, (idx / w) as u32))
    }
}
