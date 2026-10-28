///|
struct User {
  id : String
  username : String
  display_name : String
  main_space_id : String
} derive(Eq, @json.FromJson)

///|
struct Space {
  id : String
  name : String
  description : String
} derive(Eq, @json.FromJson)

///|
struct Document {
  id : String
  space_id : String
  title : String
  summary : String
  author : String
  updated_at : String
} derive(Eq, @json.FromJson)

///|
struct Block {
  id : String
  kind : String
  position : Int32
  content : String
} derive(Eq, @json.FromJson)

///|
struct SpaceData {
  space : Space
  documents : Array[Document]
} derive(Eq, @json.FromJson)

///|
struct DocumentData {
  document : Document
  blocks : Array[Block]
} derive(Eq, @json.FromJson)

///|
struct Response {
  status : Int32
  data : Json
} derive(Eq, @json.FromJson)

///|
enum LoadState[T] {
  Pending
  Ready(T)
  Unavailable(String)
} derive(Eq)
