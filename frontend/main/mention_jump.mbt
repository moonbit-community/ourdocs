///|
extern "js" fn location_hash() -> String =
  #|() => location.hash.slice(1)

///|
extern "js" fn reveal_mention(editor : String, occurrence : String) -> Bool =
  #|(editor,id)=>{
  #| const scope=document.getElementById(editor);
  #| const marks=[...scope?.querySelectorAll('[data-mention-id]')||[]].filter(el=>el.dataset.mentionId===id);
  #| const first=marks[0];if(!first)return false;
  #| first.scrollIntoView({block:'center',inline:'nearest',behavior:'instant'});
  #| const stamp=String(performance.now());
  #| for(const mark of marks){mark.dataset.mentionHighlight=stamp;setTimeout(()=>{if(mark.dataset.mentionHighlight===stamp)delete mark.dataset.mentionHighlight;},2200);}
  #| if(!first.hasAttribute('tabindex'))first.tabIndex=-1;
  #| first.focus({preventScroll:true});
  #| return true;
  #|}

///|
fn mention_jump(
  editor : String,
  target : @rabbita.Val[(String, Int32)],
  language : @rabbita.Val[String],
  saved : @rabbita.Val[LiveView],
) -> @rabbita.Val[@html.Html] {
  target.switch_by(
    target => {
      let (occurrence, _) = target
      if occurrence.is_empty() {
        return @rabbita.Val::constant(nothing)
      }
      let (attempt, _) = @rabbita.create_state_with_input(
        input=saved.map(view => view.connection == "connected"),
        init=(_, _) => (0, @rabbita.none),
        update=(attempt, online, _ : Unit, _) => {
          if reveal_mention(editor, occurrence) {
            (-1, @rabbita.none)
          } else if online {
            (attempt + 1, @rabbita.none)
          } else {
            (0, @rabbita.none)
          }
        },
        subscriptions=(attempt, _, emit) => {
          if attempt >= 0 && attempt < 8 {
            @sub.every(150, emit(()))
          } else {
            @sub.none
          }
        },
      )
      attempt.view2(language, (attempt, language) => {
        if attempt >= 8 {
          p(
            class="mention-unavailable",
            attrs=Attrs::build().role("status"),
            @i18n.text(language, "mention.removed"),
          )
        } else {
          nothing
        }
      })
    },
    by=target => target.0 + ":" + target.1.to_string(),
  )
}
