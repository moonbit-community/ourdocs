///|
#derive(Eq)
enum FolderAction {
  AddFolder(String?)
  RenameFolderItem(Folder)
  RelocateFolder(Folder)
  FileDocument(Document)
  DeleteFolderItem(Folder)
}

///|
#derive(Eq)
struct FolderForm {
  action : FolderAction?
  name : String
  destination : String?
  request_id : String
  busy : Bool
  error : String
}

///|
let empty_folder_form : FolderForm = {
  action: None,
  name: "",
  destination: None,
  request_id: "",
  busy: false,
  error: "",
}

///|
enum FolderMsg {
  OpenFolderForm(FolderAction, String)
  CloseFolderForm
  FolderName(String)
  FolderDestination(String)
  SubmitFolderForm(String)
  FolderResponse(FolderAction, Response)
}

///|
extern "js" fn set_folder_dialog(open : Bool, opener : String) -> Unit =
  #|(open, opener) => {
  #|  const dialog = document.getElementById('workspace-folder-dialog');
  #|  if (!dialog) return;
  #|  if (open && !dialog.open) {
  #|    document.getElementById(opener)?.focus({ preventScroll: true });
  #|    dialog.showModal();
  #|  } else if (!open && dialog.open) dialog.close();
  #|}

///|
extern "js" fn folder_name_value() -> String =
  #|() => document.getElementById('folder-name')?.value ?? ''

///|
fn folder_dialog_command(open : Bool, opener~ : String = "") -> @rabbita.Cmd {
  @cmd.custom_cmd(_ => set_folder_dialog(open, opener), kind=@cmd.after_render)
}

///|
fn folder_action_parent(action : FolderAction, index : FolderIndex) -> String? {
  match action {
    AddFolder(parent) => parent
    RenameFolderItem(folder)
    | RelocateFolder(folder)
    | DeleteFolderItem(folder) =>
      index.find(folder.id).bind(folder => folder.parent_id)
    FileDocument(document) => index.locations.get(document.id)
  }
}

///|
fn folder_destinations(
  index : FolderIndex,
  action : FolderAction,
  root : String,
) -> Array[(String, String)] {
  let choices = [("/", root)]
  for folder in index.folders {
    let trail = index.trail(Some(folder.id))
    if action is RelocateFolder(source) &&
      trail.iter().any(item => item.id == source.id) {
      continue
    }
    choices.push((folder.id, trail.map(item => item.name).join(" / ")))
  }
  choices
}

///|
fn folder_ready(
  state : FolderForm,
  action : FolderAction,
  index : FolderIndex,
) -> Bool {
  if state.busy {
    return false
  }
  match action {
    AddFolder(_) | RenameFolderItem(_) => !state.name.trim().is_empty()
    DeleteFolderItem(_) => true
    RelocateFolder(_) | FileDocument(_) =>
      state.destination != folder_action_parent(action, index) &&
      folder_destinations(index, action, "")
      .iter()
      .any(option => option.0 == state.destination.unwrap_or("/"))
  }
}

///|
fn folder_request(
  state : FolderForm,
  action : FolderAction,
  space : String,
  owner : String,
  emit : @rabbita.Emit[FolderMsg],
) -> @rabbita.Cmd {
  let collection = "/api/spaces/" + space + "/folders"
  let (path, verb, body) : (String, String, Json) = match action {
    AddFolder(parent) =>
      (
        collection,
        "POST",
        {
          "name": Json(state.name),
          "parent_id": folder_id_json(parent),
          "request_id": Json(state.request_id),
        },
      )
    RenameFolderItem(folder) =>
      (
        collection + "/" + encoded(folder.id),
        "PUT",
        { "name": Json(state.name) },
      )
    RelocateFolder(folder) =>
      (
        collection + "/" + encoded(folder.id),
        "PUT",
        { "parent_id": folder_id_json(state.destination) },
      )
    FileDocument(document) =>
      (
        "/api/documents/" + encoded(document.id) + "/folder",
        "PUT",
        { "folder_id": folder_id_json(state.destination) },
      )
    DeleteFolderItem(folder) =>
      (collection + "/" + encoded(folder.id), "DELETE", Json::null())
  }
  request(
    path,
    verb,
    body,
    emit.map(response => FolderResponse(action, response)),
    owner~,
  )
}

///|
fn folder_changed(
  state : FolderForm,
  action : FolderAction,
  response : Response,
  space : String,
) -> (String, (SpaceData) -> SpaceData, @rabbita.Cmd)? {
  match action {
    AddFolder(_) | RenameFolderItem(_) | RelocateFolder(_) => {
      guard response.status == 200 || response.status == 201 else {
        return None
      }
      let folder : Folder = @json.from_json(response.data) catch {
        _ => return None
      }
      let message = match action {
        AddFolder(_) => "folders.created"
        RenameFolderItem(_) => "folders.renamed"
        _ => "folders.moved"
      }
      Some(
        (
          message,
          data => { ..data, structure: Some(data.folder_index().save(folder)), },
          @rabbita.none,
        ),
      )
    }
    FileDocument(doc) if response.status == 204 =>
      Some(
        (
          "folders.documentMoved",
          data => data.file_document(doc.id, state.destination),
          @rabbita.none,
        ),
      )
    DeleteFolderItem(folder) if response.status == 204 =>
      Some(
        (
          "folders.deleted",
          data => {
            let index = data.folder_index()
            {
              ..data,
              structure: Some({
                folders: index.folders.filter(item => item.id != folder.id),
                locations: index.locations.filter((_, id) => id != folder.id),
              }),
            }
          },
          if workspace_folder_id(pathname(), space) == Some(folder.id) {
            @nav.replace_url(workspace_folder_path(space, folder.parent_id))
          } else {
            @rabbita.none
          },
        ),
      )
    _ => None
  }
}

///|
fn folders_component(
  space : String,
  owner : String,
  data : @rabbita.Val[LoadState[SpaceData]],
  language : @rabbita.Val[String],
  expired : @rabbita.Cmd,
  documents : @rabbita.Emit[DocumentManagementMsg],
) -> (@rabbita.Val[@html.Html], @rabbita.Emit[FolderMsg], @rabbita.Val[Bool]) {
  let index = data.map(data => {
    match data {
      Ready(data) => data.folder_index()
      _ => empty_folder_index
    }
  })
  let (state, emit) = @rabbita.create_state_with_input(
    input=data.map2(language, (data, language) => (data, language)),
    init=(_, _) => (empty_folder_form, @rabbita.none),
    update=(state, input, msg, emit) => {
      let (data, language) = input
      let index = match data {
        Ready(data) => data.folder_index()
        _ => empty_folder_index
      }
      match msg {
        OpenFolderForm(action, opener) if !state.busy => {
          let name = match action {
            RenameFolderItem(folder) => folder.name
            _ => ""
          }
          (
            {
              ..empty_folder_form,
              action: Some(action),
              name,
              destination: folder_action_parent(action, index),
              request_id: if action is AddFolder(_) {
                document_request_id()
              } else {
                ""
              },
            },
            folder_dialog_command(true, opener~),
          )
        }
        CloseFolderForm if !state.busy =>
          (empty_folder_form, folder_dialog_command(false))
        FolderName(name) if !state.busy => {
          let request_id = if state.action is Some(AddFolder(_)) &&
            !state.error.is_empty() {
            document_request_id()
          } else {
            state.request_id
          }
          ({ ..state, name, request_id, error: "", }, @rabbita.none)
        }
        FolderDestination(id) if !state.busy =>
          (
            {
              ..state,
              destination: if id == "/" {
                None
              } else {
                Some(id)
              },
              error: "",
            },
            @rabbita.none,
          )
        SubmitFolderForm(name) if state.action is Some(action) && !state.busy => {
          let state = { ..state, name, }
          if !folder_ready(state, action, index) {
            return (
              {
                ..state,
                error: if action is AddFolder(_) ||
                  action is RenameFolderItem(_) {
                  "account.invalid.folderName"
                } else {
                  "account.invalid.folder"
                },
              },
              @rabbita.none,
            )
          }
          (
            { ..state, busy: true, error: "", },
            folder_request(state, action, space, owner, emit),
          )
        }
        FolderResponse(action, response) if state.busy => {
          if response.status == 401 {
            return (
              empty_folder_form,
              @rabbita.batch([folder_dialog_command(false), expired]),
            )
          }
          if folder_changed(state, action, response, space)
            is Some((message, change, navigate)) {
            return (
              empty_folder_form,
              @rabbita.batch([
                documents(UpdateSpaceStructure(change)),
                folder_dialog_command(false),
                navigate,
                @toast.show(
                  message + ":" + space,
                  @i18n.text(language, message),
                  tone=Success,
                ),
              ]),
            )
          }
          let error = if response.status >= 200 && response.status < 300 {
            "server"
          } else {
            account_response_error(response)
          }
          ({ ..state, busy: false, error, }, @rabbita.none)
        }
        _ => (state, @rabbita.none)
      }
    },
  )
  (
    state.view3(index, language, (state, index, language) => {
      folder_dialog_view(state, index, language, emit)
    }),
    emit,
    state.map(state => state.busy),
  )
}
