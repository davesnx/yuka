let () = Js.log (Tiny_md5.Md5.string (Js.Dict.unsafeGet [%mel.raw "globalThis"] "input"))
