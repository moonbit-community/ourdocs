///|
#derive(Eq)
enum FolderAction {
  AddFolder(String?, reveal~ : Bool)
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
  before : String?
  request_id : String
  busy : Bool
  error : String
}

///|
let empty_folder_form : FolderForm = {
  action: None,
  name: "",
  destination: None,
  before: None,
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
  DropDocumentInFolder(String, String, String)
  PlaceFolderItem(String, String, String, Bool)
  FolderResponse(FolderAction, Response)
  FolderPlaced(String, Bool, Bool, Response)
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
extern "js" fn sidebar_folder_is_open(id : String) -> Bool =
  #|id => document.getElementById('sidebar-children-' + id)?.hidden === false

///|
fn folder_dialog_command(open : Bool, opener~ : String = "") -> @rabbita.Cmd {
  @cmd.custom_cmd(_ => set_folder_dialog(open, opener), kind=@cmd.after_render)
}

///|
fn folder_action_parent(action : FolderAction, index : FolderIndex) -> String? {
  match action {
    AddFolder(parent, ..) => parent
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
    AddFolder(_, ..) | RenameFolderItem(_) => !state.name.trim().is_empty()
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
    AddFolder(parent, ..) =>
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
    FileDocument(document) => {
      let placement : Map[String, Json] = {
        "folder_id": folder_id_json(state.destination),
      }
      if state.before is Some(before) {
        placement["before_id"] = Json(before)
      }
      (
        "/api/documents/" + encoded(document.id) + "/folder",
        "PUT",
        Json::object(placement),
      )
    }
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
    AddFolder(_, ..) | RenameFolderItem(_) | RelocateFolder(_) => {
      guard response.status == 200 || response.status == 201 else {
        return None
      }
      let folder : Folder = @json.from_json(response.data) catch {
        _ => return None
      }
      let message = match action {
        AddFolder(_, ..) => "folders.created"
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
          data => data.file_document(doc.id, state.destination, state.before),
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
  expand : @rabbita.Emit[(String, Bool)],
) -> (@rabbita.Val[@html.Html], @rabbita.Emit[FolderMsg], @rabbita.Val[Bool]) {
  let current_index : Ref[FolderIndex] = { val: empty_folder_index, }
  let index = data.map(data => {
    let index = match data {
      Ready(data) => data.folder_index()
      _ => empty_folder_index
    }
    // The pointer adapter needs the rendered index even between folder messages.
    current_index.val = index
    index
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
              request_id: if action is AddFolder(_, ..) {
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
          let request_id = if state.action is Some(AddFolder(_, ..)) &&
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
                error: if action is AddFolder(_, ..) ||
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
        DropDocumentInFolder(id, folder, before) if state.action is None &&
          !state.busy => {
          let destination = sort_folder_id(folder)
          let before = sort_folder_id(before)
          guard data is Ready(data) &&
            data.documents.iter().find_first(doc => doc.id == id) is Some(doc) &&
            (destination is None || index.find(folder) is Some(_)) &&
            index.locations.get(id) != destination else {
            return (state, @rabbita.none)
          }
          let pending = { ..state, destination, before, busy: true, }
          (
            pending,
            folder_request(pending, FileDocument(doc), space, owner, emit),
          )
        }
        PlaceFolderItem(id, parent, before, dragged) if state.action is None &&
          !state.busy => {
          let destination = sort_folder_id(parent)
          guard index.find(id) is Some(folder) &&
            index.can_place(id, destination) else {
            return (state, @rabbita.none)
          }
          let collapse = dragged && sidebar_folder_is_open(id)
          (
            { ..state, busy: true, },
            request(
              "/api/spaces/" + space + "/folders/" + encoded(id) + "/placement",
              "PUT",
              {
                "parent_id": folder_id_json(destination),
                "before_id": folder_id_json(sort_folder_id(before)),
              },
              emit.map(response => {
                FolderPlaced(
                  id,
                  folder.parent_id == destination,
                  collapse,
                  response,
                )
              }),
              owner~,
            ),
          )
        }
        FolderPlaced(id, reordered, collapse, response) if state.busy => {
          if response.status == 401 {
            return (empty_folder_form, expired)
          }
          let settle = @cmd.custom_cmd(
            _ => settle_sortable("folders", id),
            kind=@cmd.after_render,
          )
          let result : Array[Folder]? = if response.status == 200 {
            Some(@json.from_json(response.data)) catch {
              _ => None
            }
          } else {
            None
          }
          if result is Some(folders) {
            let message = if reordered &&
              folders.iter().find_first(folder => folder.id == id)
              is Some({ name, position: Some(position), .. }) {
              @i18n.text(language, "folders.reordered", params={
                "name": name,
                "position": (position + 1).to_string(),
              })
            } else {
              @i18n.text(language, "folders.moved")
            }
            return (
              empty_folder_form,
              @rabbita.batch([
                documents(
                  UpdateSpaceStructure(data => {
                    let index = { ..data.folder_index(), folders, }
                    { ..data, structure: Some(index), }
                  }),
                ),
                if collapse {
                  expand((id, false))
                } else {
                  @rabbita.none
                },
                settle,
                @toast.show("folders:placement:" + space, message, tone=Success),
              ]),
            )
          }
          let message = match account_response_error(response) {
            "folders.nameTaken" => "error.folders.nameTaken"
            "folders.invalidMove" => "error.folders.invalidMove"
            _ => "error.folders.orderSave"
          }
          (
            empty_folder_form,
            @rabbita.batch([
              settle,
              @toast.show(
                "folders:placement:" + space,
                @i18n.text(language, message),
                tone=Error,
              ),
              documents(RefreshDocuments),
            ]),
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
                if action is AddFolder(Some(parent), reveal=true) {
                  expand((parent, true))
                } else {
                  @rabbita.none
                },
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
          if state.action is None {
            return (
              empty_folder_form,
              @rabbita.batch([
                @toast.show(
                  "folders:move-error:" + space,
                  @i18n.text(language, "error.folders.documentMove"),
                  tone=Error,
                ),
                documents(RefreshDocuments),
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
    subscriptions=(_, _, emit) => {
      @sub.custom_sub(
        "document-management:" + owner + ":" + space,
        Local,
        DocumentManagementBinding(documents, emit, expand, current_index),
        @sub.SubLoader(load_document_management),
      )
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
