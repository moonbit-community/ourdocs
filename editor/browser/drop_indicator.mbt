///|
/// Transient DOM slot shared by block moves and file drops.
#external
pub type DropIndicator

///|
pub extern "js" fn create_drop_indicator() -> DropIndicator =
  #|() => {
  #|  let plan = null, placeholder = null;
  #|  const listBounds = row => {
  #|    let list = row.parentElement;
  #|    while (list.parentElement.matches('li')) list = list.parentElement.parentElement;
  #|    return list.getBoundingClientRect();
  #|  };
  #|  const listInset = row => {
  #|    const flow = listBounds(row), bounds = row.getBoundingClientRect();
  #|    return getComputedStyle(row).direction === 'rtl' ? bounds.right - flow.right : flow.left - bounds.left;
  #|  };
  #|  const anchored = () => plan?.anchor.isConnected && plan.element.parentElement === plan.parent && plan.anchor.parentElement === plan.anchorParent;
  #|  const clear = () => {
  #|    placeholder?.remove();
  #|    if (plan?.placement === 'replace-empty') plan.element.removeAttribute('data-drop-placement');
  #|    plan = null;
  #|  };
  #|  const place = () => {
  #|    if (plan.after) plan.anchor.after(placeholder);
  #|    else plan.anchor.before(placeholder);
  #|  };
  #|  const displayed = () => {
  #|    if (!anchored() || plan.element.closest('[data-folded-content]')) return false;
  #|    if (plan.placement === 'replace-empty') {
  #|      return plan.element.hasAttribute('data-empty-paragraph') && plan.element.dataset.dropPlacement === plan.placement;
  #|    }
  #|    if (plan.after && (plan.element.dataset.headingSection === 'collapsed') !== (plan.placement === 'after-heading-section')) return false;
  #|    return placeholder?.parentElement === plan.anchorParent &&
  #|      (plan.after ? plan.anchor.nextElementSibling : plan.anchor.previousElementSibling) === placeholder;
  #|  };
  #|  return {
  #|    clear, displayed, listBounds, listInset,
  #|    restore() {
  #|      if (!anchored() || plan.placement === 'replace-empty') return false;
  #|      place();
  #|      return true;
  #|    },
  #|    containsPoint(x, y) {
  #|      if (!displayed()) return false;
  #|      const rect = (plan.placement === 'replace-empty' ? plan.element : placeholder).getBoundingClientRect();
  #|      return rect.left <= x && x <= rect.right && rect.top <= y && y <= rect.bottom;
  #|    },
  #|    show(next) {
  #|      clear();
  #|      plan = next;
  #|      if (plan.placement === 'replace-empty') {
  #|        plan.element.dataset.dropPlacement = plan.placement;
  #|        return;
  #|      }
  #|      const tag = plan.anchorParent.matches('ol,ul') ? 'li' : 'div';
  #|      if (placeholder?.localName !== tag) {
  #|        placeholder = document.createElement(tag);
  #|        placeholder.className = 'editor-drop-indicator';
  #|        placeholder.setAttribute('aria-hidden', 'true');
  #|        placeholder.contentEditable = 'false';
  #|      }
  #|      const row = plan.element.parentElement;
  #|      const inset = row.matches('li') ? listInset(row) : 0;
  #|      placeholder.style.marginInlineStart = `${inset}px`;
  #|      placeholder.toggleAttribute('data-list-item', !!plan.list);
  #|      const {dataset} = placeholder;
  #|      dataset.dropTarget = plan.target;
  #|      dataset.dropAfter = String(plan.after);
  #|      dataset.dropScope = plan.scope;
  #|      dataset.dropPlacement = plan.placement;
  #|      place();
  #|    },
  #|  };
  #|}
