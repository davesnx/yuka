let () =
  let s = Js.Dict.unsafeGet [%mel.raw "globalThis"] "input" in
  Js.log (Tiny_md5.Md5.to_hex (Tiny_md5.Md5.string s))
