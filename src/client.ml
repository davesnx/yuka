include Island

type container = Host.node

let container _ = None
type 'a promise = 'a Host.promise

let promise_map = Host.promise_map

type lazy_entry = unit

let lazy_entry ~name:_ _ = ()

let acting : Base.owner option ref = ref None
let in_flight send = send ignore
let own_call _ _ = ()

let browser_only () = invalid_arg "Yuka: browser only"
let render _ _ = browser_only ()
let hydrate _ _ = browser_only ()
let render_root _ = browser_only ()
let stop_roots () = ()
let start ?lazy_entries:_ _ = browser_only ()
let stop ?keep:_ () = ()
let abort_calls () = ()
let stop_within ?keep:_ _ = ()
let in_kept _ _ = false
let props_key = "__yuka_props"
let has_handler _ _ _ = false
let on_error : (string -> unit) ref = ref ignore
let use_element () = ()
let use_url_check () = ()
let use_props () = ()
let use_await () = ()
let use_slot () = ()
let use_catch () = ()
let at _ = None
let mount_at _ _ _ = browser_only ()
let hole_start_at _ = browser_only ()
let comment_at _ _ = browser_only ()
let drop_rest_at _ = browser_only ()
let skip_region _ = browser_only ()
let off_page_at _ _ _ = browser_only ()
let use_actions () = ()
