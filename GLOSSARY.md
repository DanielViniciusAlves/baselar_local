# Baselar

This glossary defines the document-ingestion and read-aloud language shared by
Baselar's application and its planned extraction service.

## Document extraction

**Extraction snapshot**:
A private, immutable, versioned representation of one source-document version
produced by a particular extraction schema and extractor release.
_Avoid_: parsed PDF, extracted document

**Study block**:
A page-ordered unit of normalized study text with structure, source geometry,
and running-matter classification. It is the common input to chunking and the
reader.
_Avoid_: span, line, chunk

**Running matter**:
Repeated or navigational page content, such as a header, footer, or page
number, that may be omitted from study text at a selected confidence level.
_Avoid_: noise, junk text

**Running-matter filter**:
A read-time policy that chooses which classified running-matter study blocks to
include. It does not modify an extraction snapshot or retrieval chunks.
_Avoid_: deletion mode, cleanup setting

**Geometry anchor**:
One or more PDF-native bounding boxes attached to a study block, sufficient to
locate that block in an original PDF page.
_Avoid_: Markdown coordinate, screen rectangle

**Reader window**:
An authorized, bounded range of persisted extraction pages returned around the
page currently being read.
_Avoid_: extraction stream, playback buffer
