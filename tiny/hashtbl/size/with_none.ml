external log : 'a -> unit = "log" [@@mel.scope "console"]

let () = log 1
