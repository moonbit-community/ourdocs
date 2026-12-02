///|
/// Convert Office's consecutive list paragraphs to the semantic tree used by
/// HTML paste. A continuation paragraph is content owned by its list item.
fn normalize_office_lists(nodes : Array[ClipboardNode]) -> Array[ClipboardNode] {
  let output : Array[ClipboardNode] = []
  let lists : Array[(Int32, String, ClipboardNode)] = []
  for node in nodes {
    let node = { ..node, children: normalize_office_lists(node.children), }
    let instance = node.attrs.get("office-list").unwrap_or("")
    let indent = node.attrs.get("office-indent")
    if instance.is_empty() {
      if node.tag == "#text" && node.text.trim().is_empty() && !lists.is_empty() {
        continue
      }
      if indent is Some(_) {
        let mut owner = None
        for index = lists.length() - 1; index >= 0; index = index - 1 {
          if lists[index].2.children.last() is Some(item) &&
            item.attrs.get("office-indent") == indent {
            owner = Some(item)
            lists.truncate(index + 1)
            break
          }
        }
        if owner is Some(item) {
          item.children.push({
            tag: "#office-content",
            text: "",
            attrs: {},
            children: [node],
          })
          continue
        }
      }
      lists.clear()
      output.push(node)
      continue
    }
    let level = node.attrs["office-level"][0].to_int() - '0'.to_int()
    let kind = node.attrs["office-kind"]
    while lists.last() is Some((previous, _, _)) && previous > level {
      lists.pop() |> ignore
    }
    if lists.last() is Some((previous, group, list)) && previous == level {
      if group == instance && list.tag == kind {
        list.children.push({ ..node, tag: "li", })
        continue
      }
      lists.pop() |> ignore
    }
    let list : ClipboardNode = {
      tag: kind,
      text: "",
      attrs: {},
      children: [{ ..node, tag: "li", }],
    }
    if lists.last().bind(frame => frame.2.children.last()) is Some(parent) {
      parent.children.push(list)
    } else {
      output.push(list)
    }
    lists.push((level, instance, list))
  }
  output
}
