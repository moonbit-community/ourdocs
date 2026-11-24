///|
#derive(Eq, @json.FromJson, @json.ToJson)
struct User {
  id : String
  username : String
  display_name : String
  main_space_id : String
  avatar_version : String?
}

///|
#derive(Eq, @json.FromJson)
struct Space {
  id : String
  name : String
  description : String
}

///|
#derive(Eq, @json.FromJson, @json.ToJson)
struct Document {
  id : String
  space_id : String
  title : String
  summary : String
  author : String
  author_id : String?
  updated_at : String
  title_revision : Int32
}

///|
#derive(Eq, @json.FromJson)
struct SpaceData {
  space : Space
  documents : Array[Document]
  structure : FolderIndex?
}

///|
#derive(Eq, @json.FromJson)
struct Folder {
  id : String
  name : String
  parent_id : String?
  position : Int32?
}

///|
#derive(Eq, @json.FromJson)
struct FolderIndex {
  folders : Array[Folder]
  locations : Map[String, String]
}

///|
#derive(Eq, @json.FromJson)
struct DocumentData {
  document : Document
  content : StoredState
  image_dimensions : Map[String, @core.ImageDimensions]?
  access : DocumentAccess?
  contributors : DocumentContributors?
}

///|
#derive(Eq, @json.FromJson, @json.ToJson)
struct DocumentContributor {
  id : String
  name : String
}

///|
#derive(Eq, @json.FromJson, @json.ToJson)
struct DocumentContributors {
  version : Int32
  people : Array[DocumentContributor]
}

///|
#derive(Eq, @json.FromJson, @json.ToJson)
struct DocumentAccess {
  can_edit : Bool
  can_share : Bool
  shared_only : Bool
}

///|
fn DocumentData::can_edit(self : DocumentData) -> Bool {
  self.access.map(access => access.can_edit).unwrap_or(true)
}

///|
fn DocumentData::shared_only(self : DocumentData) -> Bool {
  self.access is Some({ shared_only: true, .. })
}

///|
#derive(Eq, @json.FromJson)
struct Response {
  status : Int32
  data : Json
}

///|
#derive(Eq)
enum LoadState[T] {
  Pending
  Ready(T)
  Unavailable(String)
}

///|
#derive(Eq, @json.FromJson, @json.ToJson)
struct StoredState {
  state : String
  schema_version : Int32
  revision : Int32
  updated_at : String
}
