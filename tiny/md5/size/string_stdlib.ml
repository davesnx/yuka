let () = Js.log (Digest.string (Js.Dict.unsafeGet [%mel.raw "globalThis"] "input"))
