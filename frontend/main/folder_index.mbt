///|
let empty_folder_index : FolderIndex = { folders: [], locations: Map([]), }

///|
fn SpaceData::folder_index(self : SpaceData) -> FolderIndex {
  self.structure.unwrap_or(empty_folder_index)
}

///|
fn FolderIndex::find(self : FolderIndex, id : String) -> Folder? {
  self.folders.iter().find_first(folder => folder.id == id)
}

///|
fn FolderIndex::trail(self : FolderIndex, id : String?) -> Array[Folder] {
  let path = []
  let mut next = id
  let visited : Set[String] = Set([])
  while next is Some(id) &&
        !visited.contains(id) &&
        self.find(id) is Some(folder) {
    path.push(folder)
    visited.insert(id)
    next = folder.parent_id
  }
  path.rev()
}

///|
fn FolderIndex::children(self : FolderIndex, parent : String?) -> Array[Folder] {
  self.folders.filter(folder => folder.parent_id == parent)
}

///|
fn FolderIndex::can_place(
  self : FolderIndex,
  id : String,
  parent : String?,
) -> Bool {
  guard parent is Some(parent_id) else { return true }
  self.find(parent_id) is Some(_) &&
  self.trail(parent).iter().all(ancestor => ancestor.id != id)
}

///|
fn FolderIndex::file(
  self : FolderIndex,
  document : String,
  destination : String?,
) -> FolderIndex {
  let locations = self.locations.copy()
  if destination is Some(id) {
    locations[document] = id
  } else {
    locations.remove(document)
  }
  { ..self, locations, }
}

///|
fn FolderIndex::save(self : FolderIndex, folder : Folder) -> FolderIndex {
  let folders = [..self.folders.filter(item => item.id != folder.id), folder]
  folders.sort_by((a, b) => {
    let position = a.position
      .unwrap_or(0x7fffffff)
      .compare(b.position.unwrap_or(0x7fffffff))
    if position != 0 {
      return position
    }
    // Match SQLite NOCASE, which folds ASCII before comparing UTF-8 bytes.
    let name = @utf8.encode(a.name.to_lower()).lexical_compare(
      @utf8.encode(b.name.to_lower()),
    )
    if name != 0 {
      name
    } else {
      a.id.compare(b.id)
    }
  })
  { ..self, folders, }
}

///|
fn SpaceData::documents_in(
  self : SpaceData,
  folder : String?,
) -> Array[Document] {
  let index = self.folder_index()
  self.documents.filter(doc => index.locations.get(doc.id) == folder)
}

///|
fn SpaceData::file_document(
  self : SpaceData,
  id : String,
  destination : String?,
  before : String?,
) -> SpaceData {
  guard self.documents.iter().find_first(doc => doc.id == id) is Some(doc) else {
    return self
  }
  let index = self.folder_index()
  let documents = if index.locations.get(id) == destination && before is None {
    self.documents
  } else {
    let remaining = self.documents.filter(item => item.id != id)
    let position = before
      .bind(anchor => {
        remaining.search_by(item => {
          item.id == anchor && index.locations.get(item.id) == destination
        })
      })
      .unwrap_or(remaining.length())
    remaining.insert(position, doc)
    remaining
  }
  { ..self, documents, structure: Some(index.file(id, destination)), }
}

///|
fn SpaceData::reorder_in(
  self : SpaceData,
  folder : String?,
  ids : Array[String],
) -> SpaceData {
  let locations = self.folder_index().locations
  let siblings : Map[String, Document] = Map([])
  for doc in self.documents {
    if locations.get(doc.id) == folder {
      siblings[doc.id] = doc
    }
  }
  let order = ids.filter_map(id => {
    let document = siblings.get(id)
    siblings.remove(id)
    document
  })
  for doc in self.documents {
    if siblings.contains(doc.id) {
      order.push(doc)
    }
  }
  let mut cursor = 0
  let documents = self.documents.map(doc => {
    if locations.get(doc.id) == folder {
      let current = order[cursor]
      cursor += 1
      current
    } else {
      doc
    }
  })
  { ..self, documents, }
}

///|
fn workspace_folder_path(space : String, folder : String?) -> String {
  let root = "/spaces/" + space
  match folder {
    Some(id) => root + "/folders/" + encoded(id)
    None => root
  }
}

///|
fn workspace_folder_id(path : String, space : String) -> String? {
  let prefix = "/spaces/" + space + "/folders/"
  guard path.has_prefix(prefix) else { return None }
  let id = path[prefix.length():].to_owned()
  if id.has_prefix("folder-") && id.length() == 39 && !id.contains("/") {
    Some(id)
  } else {
    None
  }
}

///|
fn folder_id_json(id : String?) -> Json {
  id.map(value => Json(value)).unwrap_or(Json::null())
}

///|
fn sort_folder_id(id : String) -> String? {
  if id.is_empty() {
    None
  } else {
    Some(id)
  }
}
