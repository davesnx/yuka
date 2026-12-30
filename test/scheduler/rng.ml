type rng = { mutable s : int }

let rng seed = { s = ((seed * 7919) + 1) land 0x3FFFFFFF }

let next g =
  g.s <- ((g.s * 1103515245) + 12345) land 0x3FFFFFFF;
  g.s lsr 14

let int g n = next g mod n
let chance g p = int g 100 < p

let list n f =
  let rec go i acc = if i = 0 then List.rev acc else go (i - 1) (f () :: acc) in
  go n []
