type t = Types.event

let target e = Host.target_element (Web.DOM.Event.target e)
let target_value e = Web.DOM.HTMLInputElement.value (target e)
let target_checked e = Web.DOM.HTMLInputElement.checked (target e)
let key e = Web.DOM.KeyboardEvent.key e
let meta_key e = Web.DOM.MouseEvent.metaKey e
let ctrl_key e = Web.DOM.MouseEvent.ctrlKey e
let prevent_default e = Web.DOM.Event.preventDefault e

let stop_propagation e =
  Host.set_flag e Platform.stopped_key true;
  Web.DOM.Event.stopPropagation e

let target_tag e = Web.DOM.Element.localName (target e)
let shift_key e = Web.DOM.MouseEvent.shiftKey e
let alt_key e = Web.DOM.MouseEvent.altKey e
let client_x e = Web.DOM.MouseEvent.clientX e
let client_y e = Web.DOM.MouseEvent.clientY e
