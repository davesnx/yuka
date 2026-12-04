type navigation = { url : string; from : string; kind : [ `Push | `Replace | `Traverse | `Reload ] }

let navigating : bool Signal.t = Signal.make false
let navigation : navigation option Signal.t = Signal.make None

let link : Host.node option ref = ref None

(* Functions to run when no navigation is in flight: at once when none is,
   else when the one in flight ends, after it put in the new page or failed. *)
let idle_hooks : (unit -> unit) list ref = ref []

let when_idle f = if Signal.peek navigating then idle_hooks := f :: !idle_hooks else f ()

let set ?link:a value =
  (match !link with Some l -> Web.DOM.Element.removeAttribute "data-yuka-pending" l | None -> ());
  link := a;
  (match a with Some l -> Web.DOM.Element.setAttribute ~name:"data-yuka-pending" ~value:"" l | None -> ());
  Scheduler.batch (fun () ->
      Signal.set navigating (Option.is_some value);
      Signal.set navigation value;
      if Option.is_none value then begin
        let hooks = List.rev !idle_hooks in
        idle_hooks := [];
        List.iter (fun f -> f ()) hooks
      end)

let stream : [ `Filling | `Done | `Broken ] Signal.t = Signal.make `Done
