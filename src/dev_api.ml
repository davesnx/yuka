let trace on = if Dev.on then Dev.set_trace on

let keep codec (s : _ State.t) =
  if Dev.on then
    Dev.keep
      (fun [@u] () -> Obj.repr (Codec.encode codec (State.peek s)))
      (fun [@u] json ->
        match Codec.decode codec (Obj.obj json) with
        | Ok v ->
            Signal.quiet_set (State.signal s) v;
            None
        | Error m -> Some m);
  s
