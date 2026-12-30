# Ideas not tried
- A Printer output that skips Stdlib.Buffer (own bytes + position, word-sized copies for short
  strings): Buffer.add_substring + caml_blit_string + memmove are ~25% of the in-process profile,
  mostly call overhead on 5-40 byte strings. Large change (buffer pool, fills).
- Hand the response body to Dream without a separate OCaml string (needs a Yuka.Server body
  variant; Dream still copies into a bigstring, and the one-write test showed no gain).
- Navigate branch (Yuka-Navigate full page, shared = 0) could use the same ?frame; not on the bench.
- Upstream: Dream passes ?config:None to httpun, so each response body > 4 KB grows a new Faraday
  bigstring; a larger response_body_buffer_size would avoid it.
