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
  updated_at : String
  title_revision : Int32
}

///|
#derive(Eq, @json.FromJson)
struct SpaceData {
  space : Space
  documents : Array[Document]
}

///|
#derive(Eq, @json.FromJson)
struct DocumentData {
  document : Document
  content : StoredState
  image_dimensions : Map[String, @core.ImageDimensions]?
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
