external random : unit -> float = "random" [@@mel.scope "Math"]

let self () = int_of_float (random () *. 4294967296.)
