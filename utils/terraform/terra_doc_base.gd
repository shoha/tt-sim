@abstract
class_name TerraDocBase
extends RefCounted
## The start-up face of the terrain document (docs/systems/lazy_loading.md): the fields of TerraDoc
## and the methods start-up code calls on it, so MapDocument.terra and its readers on the start-up
## script graph (MapDocumentSnapshot, LiveEditCodec) hold a typed reference without compiling the
## terraform scripts. TerraDoc extends it and implements the abstract methods; every document is a
## TerraDoc.
##
## This script names no class outside the start-up graph (test_boot_graph.gd checks it): a type
## added here, in a hint or a call, would bring its whole web into every launch. A method whose
## body needs the terraform scripts is declared @abstract here and written in TerraDoc.

## The primitives in document order (TerraDoc's header gives the form).
var prims: Array[Dictionary] = []
## The surface table: palette surface names, which paint coats and
## paths name by index. Append only while editing (a surface keeps its index), at most
## TerraDoc.MAX_SURFACES; the bridge writes it as MapDocument.surface_ids, so an index is also the
## planes'.
var surfaces := PackedStringArray()
## The id the next add() takes; always above every id in the list.
var next_id := 1
## The derived record (TerraDoc's header; TerraCache.make_record's form), or {}.
var derived: Dictionary = {}
## Called by MapDocumentSnapshot.capture() before it copies this document, on the main thread:
## the attached TerraSession refreshes `derived` there (TerraSession.capture_for_save). Not part
## of the document: duplicate() leaves the copy's empty, and a callable whose session was freed
## is no longer valid.
var before_save := Callable()


## A copy-on-write copy (TerraDoc.duplicate): a later edit of either never reaches the other.
@abstract func duplicate() -> TerraDocBase


## The digest on the derive grid of map document `doc` (TerraDoc.digest_for), as 64 hex digits.
@abstract func digest_for(doc: MapDocument) -> String
