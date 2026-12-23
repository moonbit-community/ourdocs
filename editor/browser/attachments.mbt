///|
pub(all) struct AttachmentRenderer {
  identity : String
  render : (String, @core.AttachmentAttributes) -> @html.Html
}

///|
fn default_attachment_renderer(
  _ : String,
  attachment : @core.AttachmentAttributes,
) -> @html.Html {
  @html.span(attachment.filename)
}

///|
pub impl Eq for AttachmentRenderer with fn equal(self, other) {
  self.identity == other.identity
}
