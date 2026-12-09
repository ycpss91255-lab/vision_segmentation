use crate::mask::Mask;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct BBox {
    pub x_offset: u32,
    pub y_offset: u32,
    pub width: u32,
    pub height: u32,
}

pub fn bbox(mask: &Mask) -> BBox {
    let extent = mask
        .foreground_pixels()
        .fold(None, |acc, (x, y)| match acc {
            None => Some((x, y, x, y)),
            Some((x0, y0, x1, y1)) => Some((x0.min(x), y0.min(y), x1.max(x), y1.max(y))),
        });
    match extent {
        None => BBox::default(),
        Some((x0, y0, x1, y1)) => BBox {
            x_offset: x0,
            y_offset: y0,
            width: x1 - x0 + 1,
            height: y1 - y0 + 1,
        },
    }
}
