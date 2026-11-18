///|
/// The stable insertion intent survives file selection and upload preparation.
#derive(Eq)
pub(all) enum ImagePlacement {
  AtCursor(String)
  AtSelection(String, Bytes, Bytes)
  BeforeBlock(String)
  AfterBlock(String)
}

///|
pub fn ImagePlacement::reference(self : ImagePlacement) -> String {
  match self {
    AtCursor(id) | AtSelection(id, _, _) | BeforeBlock(id) | AfterBlock(id) =>
      id
  }
}

///|
pub extend ImagePlacement with Eq::{equal, not_equal}

///|
#external
pub type ImageFile
