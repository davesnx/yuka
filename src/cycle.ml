module Buffer = Stdlib.Buffer

open Types

type redirect = [ `See_other | `Temporary | `Permanent ]

type stop =
  | Not_found
  | Forbidden
  | Redirect of { location : string; kind : redirect }
  | Redirect_off_site of { location : string; kind : redirect }
  | Fail of string

type page = { head : Head.t; html : string; body : unit -> node }

let page ?title ?lang ?(html_attributes = []) ?(head = Head.empty) body =
  let b = Printer.Buffer.create 16 in
  List.iter
    (fun (name, value) -> Printer.add_attr b ~tag:"html" name value)
    (match lang with Some l -> ("lang", l) :: html_attributes | None -> html_attributes);
  { head = Head.merge head (Head.make ?title ()); html = Printer.Buffer.contents b; body }

let with_heads heads (p : page) = { p with head = List.fold_right Head.merge heads p.head }
let page_title (p : page) = Option.value p.head.title ~default:""

type layer = { key : string; wrap : server Kind.element -> server Kind.element }

let data_key key data = key ^ "#" ^ Option.value (Data_digest.of_value data) ~default:"-"
type plan = { layers : layer list; page : page; overlay : page option }

type keep = { max_age : float option }
type cache = { control : string; keep : keep option }

let control control = { control; keep = None }
let no_store = control "no-store"
let no_cache = control "no-cache"
let private_cache ~max_age = control ("private, max-age=" ^ string_of_int max_age)

let public ?s_max_age ~max_age () =
  control
    ("public, max-age=" ^ string_of_int max_age
    ^ match s_max_age with Some s -> ", s-maxage=" ^ string_of_int s | None -> "")

let immutable = control "public, max-age=31536000, immutable"
let keep ?max_age (c : cache) = { c with keep = Some { max_age = Option.map float_of_int max_age } }

let same_name a b = String.equal (String.lowercase_ascii a) (String.lowercase_ascii b)

let has_header name headers = List.exists (fun (n, _) -> same_name n name) headers

let set_header ((name, _) as h) headers =
  List.filter (fun (n, _) -> not (same_name n name)) headers @ [ h ]

let merge_headers lists =
  List.fold_left
    (fun acc l -> List.filter (fun (n, _) -> not (has_header n l)) acc @ l)
    [] lists

let security_headers =
  [
    ("x-content-type-options", "nosniff");
    ("referrer-policy", "strict-origin-when-cross-origin");
    ("x-frame-options", "SAMEORIGIN");
  ]

let rule_headers lists =
  List.filter (fun (_, v) -> not (String.equal v "")) (merge_headers (security_headers :: lists))

type rules = {
  headers : (string * string) list;
  cache : string option;
  keep : keep option;
  prefetch : Prefetch.level;
  prerender : bool;
}

let answer_cache headers cache =
  match List.find_opt (fun (n, _) -> same_name n "cache-control") headers with
  | Some (_, v) -> Some v
  | None -> cache

let mentions text part =
  let n = String.length part in
  let rec at i = i + n <= String.length text && (String.sub text i n = part || at (i + 1)) in
  at 0

let shared_cache value =
  let v = String.lowercase_ascii value in
  mentions v "public" || mentions v "s-maxage"

let lasting cache =
  List.exists
    (fun d ->
      match String.split_on_char '=' (String.trim d) with
      | [ "max-age"; n ] -> Option.fold ~none:false ~some:(fun n -> n > 0) (int_of_string_opt n)
      | _ -> false)
    (String.split_on_char ',' cache)

let rules ~headers ?cache ?(prefetch = Prefetch.default) ~prerender () =
  let headers = rule_headers headers in
  let keep = Option.bind cache (fun (c : cache) -> c.keep) in
  let cache = Option.map (fun (c : cache) -> c.control) cache in
  let prefetch =
    match prefetch with
    | `Idle when not (Option.fold ~none:false ~some:lasting (answer_cache headers cache)) -> `Visible
    | p -> p
  in
  { headers; cache; keep; prefetch; prerender }

type body =
  | String of string
  | Stream of ((string -> unit Async.t) -> unit Async.t)
  | Fixed of { length : int; write : (string -> int -> int -> unit) -> unit }

let fixed_to_string ~length write =
  let out = Bytes.create length and at = ref 0 in
  write (fun s off len ->
      Bytes.blit_string s off out !at len;
      at := !at + len);
  if !at <> length then invalid_arg "Yuka.Server.fixed_to_string: the body does not have its length";
  Bytes.unsafe_to_string out

let discard write = write (fun _ _ _ -> ())
type response = { status : int; headers : (string * string) list; body : body }

let response ?(status = 200) ?(headers = []) body = Async.return { status; headers; body }

let with_type kind ?(status = 200) ?(headers = []) text =
  Async.return
    { status; headers = merge_headers [ [ ("content-type", kind) ]; headers ]; body = String text }

let text ?status ?headers s = with_type "text/plain; charset=utf-8" ?status ?headers s
let html ?status ?headers s = with_type "text/html; charset=utf-8" ?status ?headers s
let json ?status ?headers codec v =
  with_type "application/json" ?status ?headers (Json.to_string (Codec.encode codec v))

let see_other location =
  Async.return { status = 303; headers = [ ("location", location) ]; body = String "" }

let tree_digest = Host.tree_digest

type fallback = { layers : layer list; not_found : string -> page; error : unit -> page }

let heading text () = Element { tag = "h1"; attrs = []; children = [ Text text ] }
let default_not_found _ = page ~title:"Not Found" (heading "Not Found")
let default_error () = page ~title:"Error" (heading "Internal Server Error")

type target =
  | Page of {
      rules : rules;
      guards : (unit -> (unit, stop) result Async.t) list;
      load : unit -> (plan, stop) result Async.t;
      fallback : fallback;
    }
  | Handler of {
      rules : rules;
      action : bool;
      cross_origin : bool;
      guards : (unit -> (unit, stop) result Async.t) list;
      run : unit -> response Async.t;
    }

type app =
  | App : {
      build : string;
      headers : (string * string) list;
      prerender : string list;
      prefetch : Prefetch.level;
      find : Router.meth -> string list -> (string * string) list -> 'r Router.lookup;
      resolve : Types.context -> 'r -> target;
      missing : fallback;
    }
      -> app

let app ~build ~headers ~prerender ~pages ~find ~resolve ~missing =
  let highest a (r : rules) = if Prefetch.rank r.prefetch > Prefetch.rank a then r.prefetch else a in
  App
    {
      build;
      headers = rule_headers [ headers ];
      prerender;
      prefetch = List.fold_left highest `Off pages;
      find;
      resolve;
      missing;
    }

let failure e = Fail (Host.exn_to_string e)

let settle a =
  let r, resolve, _ = Async.make () in
  Async.on_settled a (function
    | Async.Done v -> resolve v
    | Async.Failed m -> resolve (Error (Fail m))
    | Async.Pending -> ());
  r

let protect f = match f () with a -> settle a | exception e -> Async.return (Error (failure e))

let loaded a k =
  let r, resolve, _ = Async.make () in
  Async.on_settled a (function
    | Async.Done (Ok v) -> Async.on_settled (protect (fun () -> k v)) (function
        | Async.Done x -> resolve x
        | Async.Failed m -> resolve (Error (Fail m))
        | Async.Pending -> ())
    | Async.Done (Error s) -> resolve (Error s)
    | Async.Failed m -> resolve (Error (Fail m))
    | Async.Pending -> ());
  r

type assets = {
  dir : string;
  entry : string;
  digest : string;
  import_map : (string * string) list;
  preload : string -> string list;
  immutable : string -> bool;
  islands : string list;
}

let fingerprint text =
  let hash seed =
    String.fold_left (fun h c -> (h lxor Char.code c) * 0x01000193 land 0xffffffff) seed text
  in
  Printf.sprintf "%08x%08x" (hash 0x811c9dc5) (hash 0x050c5d1f)

let modules ~dir ~entry ~manifest ~packages ~digest =
  let entry = Server.normalize entry in
  let base =
    match String.rindex_opt entry '/' with
    | Some i -> "/_yuka/app/" ^ String.sub entry 0 (i + 1)
    | None -> "/_yuka/app/"
  in
  Result.map
    (fun preload ->
      {
        dir;
        entry;
        digest = fingerprint (String.concat "\n" (entry :: manifest :: digest :: packages));
        import_map = Server.import_map ~url:"/_yuka/app" packages;
        preload;
        immutable = (fun _ -> false);
        islands =
          (match Json.of_string manifest with
          | Ok (`Assoc fields) -> List.concat_map (fun (name, _) -> preload name) fields
          | _ -> []);
      })
    (Server.preload_urls ~manifest ~base ())

let outputs metafile =
  match Json.of_string metafile with
  | Ok (`Assoc top) -> (
      match List.assoc_opt "outputs" top with
      | Some (`Assoc outs) -> Ok (List.map (fun (file, _) -> Server.normalize file) outs)
      | _ -> Error "Yuka.Server.bundle: metafile has no outputs object")
  | Ok _ -> Error "Yuka.Server.bundle: metafile is not an object"
  | Error m -> Error ("Yuka.Server.bundle: bad metafile JSON: " ^ m)

let bundle ~dir ~entry ~manifest ~metafile =
  let ( let* ) = Result.bind in
  let entry = Server.normalize entry in
  let* outputs = outputs metafile in
  let hashed = List.filter (fun f -> not (String.equal f entry)) outputs in
  let* preload = Server.preload_urls ~caller:"Yuka.Server.bundle" ~manifest ~base:"/_yuka/app/" ~metafile ~entry () in
  Ok
    {
      dir;
      entry;
      digest = fingerprint (String.concat "\n" [ entry; manifest; metafile ]);
      import_map = [];
      preload;
      immutable = (fun path -> List.exists (String.equal path) hashed);
      islands = [];
    }

type dev = { state : unit -> string }

let dev_default = {|{"session":"","build":0,"page":0,"server":0,"error":null}|}

let dev_state () =
  let file = Sys.getenv_opt "YUKA_DEV_FILE" in
  let state () =
    match file with
    | None -> dev_default
    | Some f -> (
        match Host.read_file f with
        | None -> dev_default
        | Some text when String.trim text = "" -> dev_default
        | Some text ->
            let text = String.trim text in String.concat " " (String.split_on_char '\n' text))
  in
  { state }

let dev_script ?nonce ?(islands = []) ~base state =
  let safe text = String.concat "\\u003c" (String.split_on_char '<' text) in
  "<script" ^ Printer.nonce_attr nonce ^ ">(function(){var s=" ^ safe state ^ ",I="
  ^ safe (Json.to_string (`List (List.map (fun u -> `String u) islands)))
  ^ {|.map(function(u){return new URL(u,location.href).pathname}),b=s.build,p=s.page,v=s.server,k="yuka-dev-scroll",o=null,c=null,U=false;try{var y=sessionStorage.getItem(k);if(y!==null){sessionStorage.removeItem(k);addEventListener("load",function(){scrollTo(0,+y)})}}catch(e){}|}
  ^ {|function show(t){if(!t){if(o){o.remove();o=null}return}if(!o){o=document.createElement("pre");o.id="yuka-dev-error";o.style.cssText="position:fixed;inset:0;z-index:2147483647;margin:0;padding:16px;overflow:auto;background:rgba(30,0,0,.94);color:#fdd;font:13px/1.4 monospace;white-space:pre-wrap"}o.textContent=t;(document.body||document.documentElement).appendChild(o)}|}
  ^ {|function reload(){if(c){c.abort();c=null}try{sessionStorage.setItem(k,String(scrollY))}catch(x){}location.reload()}|}
  ^ {|function skip(n){return n.nodeType===1&&(/^yuka-dev-/.test(n.id)||n.id==="yuka-announcer"||n.localName==="yuka-overlay"||n.localName==="link"&&n.hasAttribute("data-yuka-css"))}|}
  ^ {|function kids(n){return Array.prototype.filter.call(n.childNodes,function(x){return!skip(x)})}|}
  ^ {|function has(n){return n.nodeType===1&&(n.localName==="yuka-island"||!!n.querySelector("yuka-island"))}function held(n){return!!n.querySelector("yuka-island")||n.innerHTML.indexOf("<!--[$")>=0}|}
  ^ {|function same(a,b){if(a.attributes.length!==b.attributes.length)return false;for(var i=0;i<b.attributes.length;i++)if(a.getAttribute(b.attributes[i].name)!==b.attributes[i].value)return false;return true}|}
  ^ {|function props(d){var m={};d.querySelectorAll("script[data-yuka-props]").forEach(function(x){m[x.getAttribute("data-yuka-props")]=x.textContent});return m}|}
  ^ {|function patch(a,b,go,P,Q){var i;if(a.nodeType===1&&a.localName==="yuka-island")return b.nodeType===1&&b.localName==="yuka-island"&&!held(a)&&!held(b)&&same(a,b)&&P[a.getAttribute("data-id")]===Q[b.getAttribute("data-id")];|}
  ^ {|if(a.nodeType!==b.nodeType||a.nodeName!==b.nodeName){if(has(a)||has(b))return false;if(go)a.parentNode.replaceChild(document.importNode(b,true),a);return true}|}
  ^ {|if(a.nodeType!==1){if(go&&a.nodeValue!==b.nodeValue)a.nodeValue=b.nodeValue;return true}|}
  ^ {|if(go&&!same(a,b)){for(i=a.attributes.length-1;i>=0;i--)if(!b.hasAttribute(a.attributes[i].name))a.removeAttribute(a.attributes[i].name);for(i=0;i<b.attributes.length;i++)a.setAttribute(b.attributes[i].name,b.attributes[i].value)}|}
  ^ {|var x=kids(a),z=kids(b),r=x.length?x[x.length-1].nextSibling:a.firstChild;for(i=0;i<x.length||i<z.length;i++){if(i>=z.length){if(has(x[i]))return false;if(go)a.removeChild(x[i])}else if(i>=x.length){if(has(z[i]))return false;if(go)a.insertBefore(document.importNode(z[i],true),r)}else if(!patch(x[i],z[i],go,P,Q))return false}return true}|}
  ^ {|function swap(F){if(c)c.abort();var a=c=new AbortController(),L=location.href;fetch(L,{headers:{"Yuka-Navigate":"-"},credentials:"same-origin",cache:"no-store",signal:a.signal}).then(function(r){return r.text().then(function(t){if(a!==c)return;|}
  ^ {|var m=document.querySelector('meta[name="yuka-build"]'),B=r.headers.get("yuka-build"),h=(r.headers.get("content-type")||"").toLowerCase();if(r.redirected||r.status<200||r.status>299||h.indexOf("text/html")!==0||!m||!B||!F&&m.getAttribute("content")!==B||document.querySelector("yuka-overlay"))return reload();|}
  ^ {|if(location.href!==L)return swap(F);var n=new DOMParser().parseFromString(t,"text/html"),P=props(document),Q=props(n);if(!patch(document.body,n.body,false,P,Q))return reload();patch(document.body,n.body,true,P,Q);if(F)m.setAttribute("content",B);document.title=n.title;|}
  ^ {|n.querySelectorAll("link[data-yuka-css]").forEach(function(l){var u=l.getAttribute("href");if(!Array.prototype.some.call(document.querySelectorAll("link[data-yuka-css]"),function(e){return e.getAttribute("href")===u}))document.head.appendChild(document.importNode(l,true))});c=null})}).catch(function(){if(a===c)reload()})}|}
  ^ {|function update(d){var f=window.__yuka_dev&&window.__yuka_dev.hot,u=[],ok=typeof f==="function"&&Array.isArray(d.files);if(ok)d.files.forEach(function(x){if(/\.css$/.test(x))return;var a=new URL(|} ^ Json.to_string (`String (base ^ "/_yuka/app/")) ^ {|+x,location.href).pathname;if(I.indexOf(a)<0)ok=false;else u.push(a+"?v="+d.page)});|}
  ^ {|if(!ok||!u.length)return reload();U=true;f(u).then(function(r){U=false;if(r)swap(true);else reload()},function(){U=false;reload()})}|}
  ^ {|var e=new EventSource(|} ^ Json.to_string (`String (base ^ "/_yuka/dev")) ^ {|);e.onmessage=function(m){var d=JSON.parse(m.data);show(d.error);if(d.error)return;if(d.session!==s.session){s.session=d.session;p=d.page;reload();return}if(d.page>p){var w=d.from===p&&!U;p=d.page;if(w)update(d);else reload()}else if(d.server>v){v=d.server;swap()}|}
  ^ {|if(d.build>b){b=d.build;document.querySelectorAll('link[rel="stylesheet"]').forEach(function(l){if(l.hasAttribute("data-yuka-css"))return;var u=new URL(l.getAttribute("href"),location.href);if(u.origin!==location.origin)return;u.searchParams.set("v",String(b));l.href=u.href})}}|}
  ^ {|;var q=null,iv=0;function panel(){if(q){q.remove();q=null;clearInterval(iv);return}q=document.createElement("pre");q.id="yuka-dev-panel";q.style.cssText="position:fixed;right:8px;bottom:40px;z-index:2147483646;margin:0;padding:8px 12px;max-width:min(560px,90vw);max-height:60vh;overflow:auto;background:rgba(20,20,30,.94);color:#e8e8f0;font:12px/1.4 monospace;white-space:pre-wrap;border-radius:6px";document.documentElement.appendChild(q);var f=function(){if(!q.isConnected){clearInterval(iv);q=null;return}var d=window.__yuka_dev,r=[];(d?d.islands():[]).forEach(function(i){var g=Object.create(null),w=[];r.push(i.name+" #"+i.id);i.states.forEach(function(x){if(!(x.owner in g)){g[x.owner]=[];w.push(x.owner)}g[x.owner].push(x)});w.forEach(function(o){if(o)r.push("  "+o);g[o].forEach(function(x){r.push((o?"    ":"  ")+x.name+" = "+x.value)})});if(!w.length)r.push("  no State")});var t=r.length?r.join("\n"):"No island on this page";if(q.textContent!==t)q.textContent=t};f();iv=setInterval(f,500)}function toggle(){var b=document.createElement("button");b.id="yuka-dev-toggle";b.type="button";b.textContent="Yuka";b.style.cssText="position:fixed;right:8px;bottom:8px;z-index:2147483646;padding:2px 8px;font:12px monospace;background:#223;color:#e8e8f0;border:1px solid #556;border-radius:4px;cursor:pointer";b.onclick=panel;document.documentElement.appendChild(b)}if(document.body)toggle();else addEventListener("DOMContentLoaded",toggle)})()</script>|}

type config = {
  id : int;
  base : string;
  dev : dev option;
  assets : assets option;
  public : (string list * string) list;
  styles : string list;
  css : (string * string) list;
  images : string option;
  head : string;
  timeout : float;
  bots : string list;
  keep_bytes : int;
  prerendered : string option;
  origins : string list option;
  log : (Types.log_level -> string -> unit) option;
  on_event : (Types.cycle_event -> unit) option;
  prerendering : bool;
  warned : string list ref;
  csp : [ `Nonce | `Hash ] option;
  before : (Types.context -> response option Async.t) option;
  sha256 : (string -> string) option;
}

let valid_file_segment s =
  s <> "" && s <> "." && s <> ".."
  && not (String.exists (fun c -> c = '/' || c = '\\' || c = '\000') s)

let public_prefix (prefix, dir) =
  match Router.split_path prefix with
  | [] ->
      invalid_arg
        ("Yuka.Server.config: public prefix " ^ Printf.sprintf "%S" prefix
       ^ " has no segment; it would hide every route")
  | segments -> (segments, dir)

let bots = [ "bot"; "crawl"; "spider"; "slurp"; "facebookexternalhit"; "whatsapp" ]

let base_char = function
  | 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '-' | '.' | '_' | '~' | '%' | '/' | '!' | '$' | '&' | '\'' | ',' | ';'
  | '=' | '@' ->
      true
  | _ -> false

let valid_base base =
  base = ""
  || String.for_all base_char base
     && base.[0] = '/'
     && List.for_all (fun s -> valid_file_segment (Router.decode ~plus:false s)) (List.tl (String.split_on_char '/' base))

type font = { family : string; weight : string; style : string; display : string; preload : bool; src : string }

let font ?(weight = "400") ?(style = `Normal) ?(display = `Optional) ?(preload = true) ~family src =
  let check name ok value =
    if value = "" || not (String.for_all ok value) then
      invalid_arg (Printf.sprintf "Yuka.Server.font: %s %S is not valid" name value)
  in
  let word = function 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | ' ' | '-' | '_' -> true | _ -> false in
  check "family" word family;
  check "weight" word weight;
  check "URL" (function '/' | '.' | ':' | '%' -> true | c -> word c && c <> ' ') src;
  {
    family;
    weight;
    style = (match style with `Normal -> "normal" | `Italic -> "italic");
    display = (match display with `Optional -> "optional" | `Swap -> "swap");
    preload;
    src;
  }

let fonts_html ~base fonts =
  let url f = Site.join base f.src in
  let link f =
    if f.preload then
      Printf.sprintf {|<link rel="preload" as="font" type="font/woff2" href="%s" crossorigin>|} (url f)
    else ""
  in
  let face f =
    Printf.sprintf {|@font-face{font-family:"%s";font-weight:%s;font-style:%s;font-display:%s;src:url("%s") format("woff2")}|}
      f.family f.weight f.style f.display (url f)
  in
  if fonts = [] then ""
  else String.concat "" (List.map link fonts) ^ "<style>" ^ String.concat "" (List.map face fonts) ^ "</style>"

let configs = ref 0

let config ?(base = "") ?assets ?(public = []) ?prerendered ?(styles = []) ?(css = []) ?images ?(fonts = []) ?(head = "") ?(timeout = 10.)
    ?(bots = bots) ?(dev = false) ?origins ?log ?csp ?before ?on_event ?(keep_bytes = 67_108_864) () =
  if not (valid_base base) then
    invalid_arg
      (Printf.sprintf
         "Yuka.Server.config: base %S is not a path prefix: it must start with /, have no trailing /, no empty, . or .. segment, and only the characters A-Z a-z 0-9 - . _ ~ %% ! $ & ' , ; = @"
         base);
  Types.config_base := base;
  incr configs;
  {
    id = !configs;
    base;
    csp;
    before;
    sha256 = None;
    dev = (if dev then Some (dev_state ()) else None);
    origins;
    log;
    on_event;
    prerendering = false;
    warned = ref [];
    assets;
    public = List.map public_prefix public;
    styles;
    css =
      List.map
        (fun (name, text) ->
          if valid_file_segment name then (name, text)
          else invalid_arg (Printf.sprintf "Yuka.Server.config: css file name %S is not one path segment" name))
        css;
    images;
    head = fonts_html ~base fonts ^ head;
    timeout;
    keep_bytes;
    bots = List.filter (fun b -> b <> "") (List.map String.lowercase_ascii bots);
    prerendered;
  }

let build_id config (App a) =
  match config.assets with
  | None -> a.build
  | Some assets -> a.build ^ assets.digest

let log config = match config.log with Some f -> f | None -> fun level m -> !Types.default_log level m
let log_quietly config level m = try log config level m with _ -> ()
let default_log sink config = match config.log with Some _ -> config | None -> { config with log = Some sink }

let prerendering config = { config with dev = None; prerendering = true; csp = None; before = None }

let prerender_config ~sha256 config =
  { (prerendering config) with sha256 = (match config.csp with Some `Hash -> Some sha256 | _ -> config.sha256) }

let css_files config = List.map (fun (file, text) -> ("_yuka/css/" ^ file, text)) config.css

let served_dirs config =
  (match config.assets with Some (a : assets) -> [ ("/_yuka/app", a.dir) ] | None -> [])
  @ (match config.images with Some dir -> [ ("/_yuka/img", dir) ] | None -> [])
  @ List.map (fun (prefix, dir) -> ("/" ^ String.concat "/" prefix, dir)) config.public

type request = {
  meth : Router.meth;
  target : string;
  header : string -> string option;
  body : limit:int -> (string, [ `Too_large ]) result Async.t;
  session : unit -> string option;
  csrf_token : unit -> string option;
  verify_csrf : string -> bool Async.t;
  backend : Types.backend;
}

type outcome =
  | Respond of response
  | File of { root : string; path : string; headers : (string * string) list }
  | Upgrade of (Live_server.connection -> unit Async.t)

let method_name : Router.meth -> string = function
  | `GET -> "GET"
  | `HEAD -> "HEAD"
  | `POST -> "POST"
  | `PUT -> "PUT"
  | `PATCH -> "PATCH"
  | `DELETE -> "DELETE"
  | `OPTIONS -> "OPTIONS"
  | `Other m -> m

let allow ms =
  let names =
    List.concat_map (function `GET -> [ "GET"; "HEAD" ] | m -> [ method_name m ]) ms
    @ [ "OPTIONS" ]
  in
  let unique =
    List.fold_left (fun acc n -> if List.exists (String.equal n) acc then acc else acc @ [ n ]) [] names
  in
  String.concat ", " unique

let no_store_header = ("cache-control", no_store.control)

let plain status message headers =
  {
    status;
    headers = merge_headers [ headers; [ ("content-type", "text/plain; charset=utf-8"); no_store_header ] ];
    body = String message;
  }

let method_not_allowed allowed = plain 405 "Method Not Allowed" [ ("allow", allowed) ]
let reply r = Async.return (Respond r)
let empty status headers = { status; headers; body = String "" }

type watch = { mutable on : bool; mutable read : bool; mutable failed : bool }

type env = {
  config : config;
  sleep : float -> unit Async.t;
  head_only : bool;
  bot : bool;
  navigate : string list option;
  overlay : bool;
  build : string;
  prefetch : Prefetch.level;
  current : string;
  route : string;
  root_headers : (string * string) list;
  exists : root:string -> path:string -> bool;
  form : (string * string * (string * string) list * (string option * string) list) option;
  csrf : (unit -> string option) option;
  context : Types.context;
  node : Live_server.node;
  live_used : bool ref;
  emit : (Types.cycle_event -> unit) option;
  watch : watch;
  keeping : bool;
  nonce : string option;
}

let timed env f x event =
  match env.emit with
  | None -> f x
  | Some emit ->
      let start = Host.clock () in
      let a = f x in
      Async.on_settled a (function
        | Async.Pending -> ()
        | st -> emit (event env.context (Host.clock () -. start) st));
      a

let outlet key inner =
  Element
    {
      tag = "yuka-outlet";
      attrs = [ Static ("data-k", key); Static ("style", "display:contents") ];
      children = [ inner ];
    }

let rec nest layers body () =
  match layers with
  | [] -> body ()
  | (l : layer) :: rest -> Kind.to_node (l.wrap (Kind.of_node (outlet l.key (Hole (nest rest body)))))

let add_vary value headers =
  let existing =
    List.concat_map
      (fun (n, v) ->
        if same_name n "vary" then
          List.filter (fun x -> x <> "") (List.map String.trim (String.split_on_char ',' v))
        else [])
      headers
  in
  let values =
    if List.exists (same_name value) existing then existing else existing @ [ value ]
  in
  set_header ("vary", String.concat ", " values) headers

let navigation_vary headers = add_vary "Yuka-Prefetch" (add_vary "Yuka-Navigate" headers)

let html_headers rule_headers extra =
  add_vary "Yuka-Overlay" @@ navigation_vary
    (merge_headers [ rule_headers; [ ("content-type", "text/html; charset=utf-8") ]; extra ])

let rec shared sent (layers : layer list) =
  match (sent, layers) with
  | s :: sent, l :: layers when String.equal s l.key && not (String.ends_with ~suffix:"#-" s) -> 1 + shared sent layers
  | _ -> 0

let speculation_rules ?nonce base =
  {|<script type="speculationrules"|} ^ Printer.nonce_attr nonce ^ {|>{"prefetch":[{"where":{"and":[{"href_matches":|}
  ^ Json.to_string (`String (if base = "" then "/*" else base ^ "{/*}?"))
  ^ {|},{"not":{"selector_matches":"[data-yuka-prefetch=off],[download],[target]"}}]},"eagerness":"conservative"}]}</script>|}

let csp_policy sources =
  "script-src "
  ^ (match sources with [] -> "'none'" | sources -> String.concat " " sources ^ " 'strict-dynamic'")
  ^ "; object-src 'none'; base-uri 'none'"

let base64 raw =
  let alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/" in
  let n = String.length raw in
  String.init
    ((n + 2) / 3 * 4)
    (fun i ->
      let group = i / 4 * 3 in
      let byte k = if group + k < n then Char.code raw.[group + k] else 0 in
      let bits = (byte 0 lsl 16) lor (byte 1 lsl 8) lor byte 2 in
      if group + (i mod 4) - 1 >= n then '=' else alphabet.[(bits lsr (18 - (6 * (i mod 4)))) land 63])

let at_ci html i part =
  let n = String.length part in
  i + n <= String.length html && String.lowercase_ascii (String.sub html i n) = part

let script_end html i =
  i + 7 > String.length html
  || match html.[i + 7] with ' ' | '\t' | '\n' | '\r' | '\012' | '>' | '/' -> true | _ -> false

let start_tag_attributes html from =
  let n = String.length html in
  let rec skip i = if i < n && String.contains " \t\n\r\012/" html.[i] then skip (i + 1) else i in
  let rec ws i = if i < n && String.contains " \t\n\r\012" html.[i] then ws (i + 1) else i in
  let rec name_end i = if i < n && not (String.contains " \t\n\r\012/>=" html.[i]) then name_end (i + 1) else i in
  let rec value_end i = if i < n && not (String.contains " \t\n\r\012>" html.[i]) then value_end (i + 1) else i in
  let rec attrs i acc =
    let i = skip i in
    if i >= n then (List.rev acc, n)
    else if html.[i] = '>' then (List.rev acc, i + 1)
    else
      let j = name_end i in
      let name = String.lowercase_ascii (String.sub html i (j - i)) in
      let k = ws j in
      if k < n && html.[k] = '=' then
        let v = ws (k + 1) in
        let value, after =
          if v < n && (html.[v] = '"' || html.[v] = '\'') then
            match String.index_from_opt html (v + 1) html.[v] with
            | Some e -> (String.sub html (v + 1) (e - v - 1), e + 1)
            | None -> (String.sub html (v + 1) (n - v - 1), n)
          else
            let e = value_end v in
            (String.sub html v (e - v), e)
        in
        attrs after ((name, value) :: acc)
      else attrs (max j (i + 1)) ((name, "") :: acc)
  in
  attrs from []

let newlines text =
  let b = Buffer.create (String.length text) in
  String.iteri
    (fun i c ->
      if c <> '\r' then Buffer.add_char b c
      else if not (i + 1 < String.length text && text.[i + 1] = '\n') then Buffer.add_char b '\n')
    text;
  Buffer.contents b

let scripts html =
  let n = String.length html in
  let rec closing i =
    if i >= n then n else if at_ci html i "</script" && script_end html (i + 1) then i else closing (i + 1)
  in
  let rec go i acc =
    if i >= n then List.rev acc
    else if at_ci html i "<!--" then
      go (match Server.find_from html "-->" (i + 2) with Some e -> e + 3 | None -> n) acc
    else if at_ci html i "<script" && script_end html i then
      let attrs, start = start_tag_attributes html (i + 7) in
      let stop = closing start in
      go stop ((i + 7, attrs, start, stop) :: acc)
    else go (i + 1) acc
  in
  go 0 []

let inline_scripts html =
  List.filter_map
    (fun (_, attrs, start, stop) ->
      if List.mem_assoc "src" attrs || not (Printer.executable (List.assoc_opt "type" attrs)) then None
      else Some (newlines (String.sub html start (stop - start))))
    (scripts html)

let add_nonce nonce html =
  match nonce with
  | None -> html
  | Some _ ->
      let b = Buffer.create (String.length html + 64) in
      let from =
        List.fold_left
          (fun from (name_end, _, _, _) ->
            Buffer.add_substring b html from (name_end - from);
            Buffer.add_string b (Printer.nonce_attr nonce);
            name_end)
          0 (scripts html)
      in
      Buffer.add_substring b html from (String.length html - from);
      Buffer.contents b

let hash_policy sha256 html =
  let sources =
    List.fold_left
      (fun acc text ->
        let source = "'sha256-" ^ base64 (sha256 text) ^ "'" in
        if List.exists (String.equal source) acc then acc else acc @ [ source ])
      [] (inline_scripts html)
  in
  let meta =
    "<meta http-equiv=\"Content-Security-Policy\" content=\""
    ^ Printer.escape ~quote:true (csp_policy sources)
    ^ "\">"
  in
  match Server.find_from html Server.viewport_meta 0 with
  | Some i ->
      let at = i + String.length Server.viewport_meta in
      String.sub html 0 at ^ meta ^ String.sub html at (String.length html - at)
  | None -> html

let module_loader url =
  let literal = String.concat "\\u003c" (String.split_on_char '<' (Json.to_string (`String url))) in
  Printer.inline_script
    ("document.head.appendChild(Object.assign(document.createElement(\"script\"),{type:\"module\",src:" ^ literal ^ "}))")

let render_now ?(overlay = false) env ~stream_end ~status ~headers layers (page : page) =
  match
    match (env.config.csp, env.navigate) with
    | Some (`Nonce | `Hash), None when Option.is_some env.nonce -> Some env.nonce
    | Some (`Nonce | `Hash), None -> Option.map Option.some (Host.random_hex 16)
    | _ -> Some None
  with
  | None -> Async.failed "Content-Security-Policy nonce: cannot read random bytes from /dev/urandom"
  | Some nonce ->
  let headers =
    match nonce with Some n -> headers @ [ ("content-security-policy", csp_policy [ "'nonce-" ^ n ^ "'" ]) ] | None -> headers
  in
  let assets = env.config.assets and base = env.config.base in
  let preload =
    match assets with
    | Some (a : assets) ->
        Some (if base = "" then a.preload else fun name -> List.map (Site.join base) (a.preload name))
    | None -> None
  in
  let entry =
    match assets with
    | Some (a : assets) ->
        let url = base ^ "/_yuka/app/" ^ a.entry in
        Some
          (if Option.is_some env.config.sha256 then module_loader url
           else "<script type=\"module\" async src=\"" ^ Printer.escape ~quote:true url ^ "\"" ^ Printer.nonce_attr nonce ^ "></script>")
    | None -> None
  in
  let import_map =
    match assets with Some a -> List.map (fun (k, v) -> (k, Site.join base v)) a.import_map | None -> []
  in
  let head extra =
    Server.head ?nonce
      ~extra:
        ("<meta name=\"yuka-build\" content=\"" ^ Printer.escape ~quote:true env.build ^ "\">"
        ^ (if env.prefetch = Prefetch.default then ""
           else "<meta name=\"yuka-prefetch\" content=\"" ^ Prefetch.name env.prefetch ^ "\">")
        ^ (if base = "" then "" else "<meta name=\"yuka-base\" content=\"" ^ Printer.escape ~quote:true base ^ "\">")
        ^ (match (env.config.dev, env.navigate) with
          | Some dev, None ->
              dev_script ?nonce
                ?islands:(Option.map (fun (a : assets) -> List.map (Site.join base) a.islands) assets)
                ~base (dev.state ())
          | _ -> "")
        ^ extra)
      ~head:(add_nonce nonce env.config.head ^ Head.to_html page.head) ~html:page.html ~import_map ~title:(page_title page) ~styles:env.config.styles ()
  in
  let routed body () = Kind.to_node (Route.provide env.route (fun () -> Kind.of_node (body ()))) in
  let build = routed (nest layers page.body) in
  let timeout = env.config.timeout and current = env.current in
  let shared_rule = List.exists (fun (n, v) -> same_name n "cache-control" && shared_cache v) headers in
  let respond ?id_prefix ?entry ?frame ?keep build =
    Server.page ?nonce ~stream:(not (env.bot || env.keeping || shared_rule || Option.is_some env.config.sha256)) ?preload ?entry ?id_prefix ?form:env.form ?csrf:env.csrf
      ~context:env.context ~current ?frame ?keep ~timeout ~sleep:env.sleep build
  in
  let streamed first piece last rest write =
    let ( >>= ) = Async.bind in
    let result, resolve, _ = Async.make () in
    Async.on_settled
      (write first >>= fun () -> rest (fun p -> write (piece p)) >>= fun islands -> write (last islands))
      (function
        | Async.Failed m ->
            log_quietly env.config `Error m;
            Option.iter (fun f -> f false) stream_end;
            resolve ()
        | Async.Done () ->
            Option.iter (fun f -> f true) stream_end;
            resolve ()
        | Async.Pending -> ());
    result
  in
  match env.navigate with
  | Some sent -> (
      let headers = set_header ("yuka-build", env.build) headers in
      let keys = List.map (fun (l : layer) -> l.key) layers in
      let answer headers wrap ?id_prefix ?entry build =
        Async.map
          (function
            | Server.Settled { body; _ } -> { status; headers; body = String (wrap body) }
            | Server.Streamed { shell; rest; _ } ->
                let piece = function Server.Fill (id, html) -> Server.part id html | Server.Value html -> Server.part "" html in
                let headers =
                  merge_headers [ headers; [ ("yuka-stream", "1"); ("content-type", "application/x-ndjson; charset=utf-8") ] ]
                in
                { status; headers; body = Stream (streamed (Server.line (`String (wrap shell))) piece (fun _ -> Server.line (`List [])) rest) })
          (respond ?id_prefix ?entry build)
      in
      match shared sent layers with
      | 0 -> answer headers (fun body -> String.concat "" [ head ""; body; "</body></html>" ]) ?entry build
      | n ->
          let n = if overlay then List.length layers else n in
          let outlet = List.nth keys (n - 1) in
          let headers =
            merge_headers
              [
                headers;
                (if overlay then ("yuka-layer", "overlay") else ("yuka-outlet", outlet))
                :: ("yuka-title", Router.encode (page_title page))
                :: (if overlay || page.html = "" then [] else [ ("yuka-html", Router.encode page.html) ]);
              ]
          in
          let below () =
            match Printer.seek ~outlet (build ()) with
            | Some node -> node
            | None ->
                if Option.is_some env.config.dev then
                  log env.config `Warn
                    ("the <yuka-outlet data-k=\"" ^ outlet
                   ^ "\"> is inside an island or a list: this page renders without the values that its layouts provide");
                routed (nest (List.filteri (fun i _ -> i >= n) layers) page.body) ()
          in
          let tags = if overlay then "" else Head.to_html page.head in
          let wrap body = if tags = "" then body else String.concat "" [ "<template data-yuka-head>"; tags; "</template>"; body ] in
          answer headers wrap ~id_prefix:(if overlay then "overlay-" else outlet ^ "-") below)
  | None ->
      let close islands =
        (if islands || env.prefetch = `Off then "" else speculation_rules ?nonce base) ^ "</body></html>"
      in
      let framed = ref false and kept = ref None in
      let frame ~islands =
        framed := true;
        (head "", close islands)
      in
      let keep length write = kept := Some (length, write) in
      let taken () =
        match !kept with
        | Some (length, write) ->
            kept := None;
            fixed_to_string ~length write
        | None -> ""
      in
      Async.map
        (function
          | Server.Settled { body = ""; _ } when !framed && Option.is_some !kept ->
              let length, write = Option.get !kept in
              kept := None;
              { status; headers; body = Fixed { length; write } }
          | Server.Settled { body; _ } when !framed -> { status; headers; body = String (taken () ^ body) }
          | Server.Settled { body; islands } ->
              let page = String.concat "" [ head ""; body; close islands ] in
              { status; headers; body = String (match env.config.sha256 with Some sha256 -> hash_policy sha256 page | None -> page) }
          | Server.Streamed { shell; fills; rest } ->
              let shell = taken () ^ shell in
              let piece = function Server.Fill (id, html) -> Server.fill_chunk ?nonce id html | Server.Value html -> html in
              { status; headers; body = Stream (streamed (head (if fills then Printer.fill_script_with nonce else "") ^ shell) piece close rest) })
        (if Option.is_some env.config.sha256 then respond ?entry build else respond ?entry ~frame ~keep build)

let render ?overlay env ~status ~headers layers page =
  match env.emit with
  | None -> render_now ?overlay env ~stream_end:None ~status ~headers layers page
  | Some emit -> (
      let request = env.context in
      emit (Types.Render_start { request });
      let start = Host.clock () in
      let seconds () = Host.clock () -. start in
      let stream_end = Some (fun ok -> emit (Types.Stream_end { request; seconds = seconds (); ok })) in
      let ended status ok = emit (Types.Render_end { request; status; seconds = seconds (); ok }) in
      match render_now ?overlay env ~stream_end ~status ~headers layers page with
      | a ->
          Async.on_settled a (function
            | Async.Done (r : response) -> ended r.status true
            | Async.Failed _ -> ended status false
            | Async.Pending -> ());
          a
      | exception e ->
          ended status false;
          raise e)

let internal_error () = plain 500 "Internal Server Error" []

let recover_with config ~last a f =
  let r, resolve, _ = Async.make () in
  let give_up m =
    log_quietly config `Error m;
    resolve (last ())
  in
  Async.on_settled a (function
    | Async.Done v -> resolve v
    | Async.Failed m -> (
        match f m with
        | b ->
            Async.on_settled b (function
              | Async.Done v -> resolve v
              | Async.Failed m -> give_up m
              | Async.Pending -> ())
        | exception e -> give_up (Host.exn_to_string e))
    | Async.Pending -> ());
  r

let recover env a f = recover_with env.config ~last:internal_error a f

let error_page env (fallback : fallback) =
  let headers = html_headers env.root_headers [ no_store_header ] in
  let give_up m =
    log env.config `Error m;
    Async.return (internal_error ())
  in
    match render env ~status:500 ~headers fallback.layers (fallback.error ()) with
    | a -> recover env a give_up
    | exception e -> give_up (Host.exn_to_string e)

let dev_error message () =
  let element tag text = Element { tag; attrs = []; children = [ Text text ] } in
  page ~title:"Error" (fun () -> Fragment [ element "h1" "Internal Server Error"; element "pre" message ])

let fail_page env fallback message =
  log env.config `Error message;
  error_page env (match env.config.dev with Some _ -> { fallback with layers = []; error = dev_error message } | None -> fallback)

let show ?overlay env ~status ~headers ~fallback layers (page : unit -> page) =
    match render ?overlay env ~status ~headers layers (page ()) with
    | a -> recover env a (fail_page env fallback)
    | exception e -> fail_page env fallback (Host.exn_to_string e)

let not_found_page env (fallback : fallback) target =
  show env ~status:404 ~headers:(html_headers env.root_headers [ no_store_header ]) ~fallback
    fallback.layers (fun () -> fallback.not_found target)

let redirect_status = function `See_other -> 303 | `Temporary -> 307 | `Permanent -> 308

let control c = c < ' ' || c = '\127'

let stopped env fallback target = function
  | Not_found -> not_found_page env fallback target
  | Forbidden -> Async.return (plain 403 "Forbidden" env.root_headers)
  | Redirect { location; kind } ->
      let host = env.context.header "host" in
      if Server.local_location ?origins:env.config.origins ~host location then
        Async.return
          (empty (redirect_status kind)
             (merge_headers [ env.root_headers; [ ("location", location); no_store_header ] ]))
      else
        fail_page env fallback
          ("redirect to " ^ String.escaped location
         ^ " is not a path on this site; use Redirect_off_site for another site")
  | Redirect_off_site { location; kind } ->
      if location = "" || String.exists control location then
        fail_page env fallback ("redirect location " ^ String.escaped location ^ " holds a control character")
      else
        Async.return
          (empty (redirect_status kind)
             (merge_headers [ env.root_headers; [ ("location", location); no_store_header ] ]))
  | Fail m -> fail_page env fallback m

let rec guard_chain = function
  | [] -> Async.return (Ok ())
  | g :: rest ->
      Async.bind (protect g) (function
        | Ok () -> guard_chain rest
        | Error _ as e -> Async.return e)

let run_guards env = function
  | [] -> guard_chain []
  | guards ->
      timed env guard_chain guards (fun request seconds st ->
          Types.Guards { request; seconds; passed = (match st with Async.Done (Ok ()) -> true | _ -> false) })

let run_load env load =
  timed env protect load (fun request seconds st ->
      Types.Loaders { request; seconds; ok = (match st with Async.Done (Ok _) -> true | _ -> false) })

let timed_action env name f =
  timed env f () (fun request seconds st ->
      Types.Action { request; name; seconds; status = (match st with Async.Done (status, _) -> status | _ -> 500) })

let rule_cache (rules : rules) headers =
  match answer_cache headers rules.cache with
  | Some c when not (has_header "cache-control" headers) -> headers @ [ ("cache-control", c) ]
  | _ -> headers

let file_path raw =
  let parts = List.map (Router.decode ~plus:false) raw in
  if parts <> [] && List.for_all valid_file_segment parts then Some (String.concat "/" parts)
  else None

let asset_miss () = plain 404 "Not Found" []

let prerender_file target =
  let path, _ = Router.split_target target in
  let parts = Router.split_path path in
  let decoded = List.map (Router.decode ~plus:false) parts in
  if not (List.for_all valid_file_segment decoded) then None
  else
    match List.rev decoded with
    | [] -> Some "index.html"
    | last :: _ when String.contains last '.' -> Some (String.concat "/" decoded)
    | _ -> Some (String.concat "/" (decoded @ [ "index.html" ]))

let prerendered_file env (rules : rules) (r : request) ~path ~query =
  match (env.config.prerendered, r.meth, query) with
  | Some root, (`GET | `HEAD), (None | Some "")
    when rules.prerender && env.navigate = None && Option.is_none env.config.dev -> (
      match prerender_file path with
      | Some file when env.exists ~root ~path:file -> Some (root, file)
      | _ -> None)
  | _ -> None

let serve_file meth ~root ~headers raw =
  match meth with
  | `GET | `HEAD -> (
      match file_path raw with
      | Some path -> Async.return (File { root; path; headers })
      | None -> reply (asset_miss ()))
  | _ -> reply (plain 405 "Method Not Allowed" [ ("allow", "GET, HEAD") ])

let csrf_answer env (r : request) =
  match r.meth with
  | `GET | `HEAD ->
      if not (Server.trusted_origin ?origins:env.config.origins r.header) then reply (plain 403 "Forbidden" [])
      else (
        match r.csrf_token () with
        | None ->
            log_quietly env.config `Error
              "/_yuka/csrf refused: the request has no session; the CSRF token needs session middleware";
            reply (internal_error ())
        | Some token ->
            reply
              {
                status = 200;
                headers = [ ("content-type", "application/json"); no_store_header ];
                body = String (Json.to_string (`Assoc [ ("csrf", `String token) ]));
              })
  | _ -> reply (method_not_allowed "GET, HEAD")

let action env (r : request) raw =
  match (raw, r.meth) with
  | [ name ], `POST -> (
      let context = env.context in
      let json (status, body) =
        Respond
          {
            status;
            headers = merge_headers [ env.root_headers; [ ("content-type", "application/json"); no_store_header ] ];
            body = String body;
          }
      in
      let name = Router.decode ~plus:false name in
      let origins = env.config.origins in
      let live = Live_server.mark_json env.node in
      match (Option.bind (r.header "content-type") Multipart.boundary, Server.find_form name) with
      | Some boundary, Some form when Server.trusted_origin ?origins r.header ->
          Async.bind (r.body ~limit:(Server.upload_limit ())) (function
            | Error `Too_large -> Async.return (json (Server.action_error 413 "request too large"))
            | Ok body -> (
                match Multipart.parse ~boundary body with
                | Error m -> Async.return (json (Server.action_error 400 ("invalid multipart body: " ^ m)))
                | Ok values ->
                    Async.map json
                      (timed_action env name (fun () ->
                           Server.answer_with ?origins ~context ~live ~name (Server.call form.Server.answer context values)))))
      | _ -> (
      match Server.accept_action ?origins ~name r.header with
      | Error e -> Async.return (json e)
      | Ok handler ->
          Async.bind (r.body ~limit:Server.max_body) (function
            | Error `Too_large -> Async.return (json (Server.action_error 413 "request too large"))
            | Ok body ->
                Async.map json
                  (timed_action env name (fun () -> Server.answer_action ?origins ~context ~live ~name handler body)))))
  | [ _ ], _ -> reply (plain 405 "Method Not Allowed" [ ("allow", "POST") ])
  | _ -> reply (asset_miss ())

let rec strip_prefix prefix parts =
  match (prefix, parts) with
  | [], rest -> Some rest
  | p :: prefix, x :: rest when String.equal p x -> strip_prefix prefix rest
  | _ -> None

let query_suffix = function Some q when q <> "" -> "?" ^ q | _ -> ""

let live_checked env fallback ~path (resp : response) =
  if not !(env.live_used) then Async.return resp
  else if env.config.prerendering then
    fail_page env fallback
      ("page " ^ path ^ " renders a Live.make, whose state depends on the request; it cannot be prerendered")
  else
    match List.find_opt (fun (n, _) -> same_name n "cache-control") resp.headers with
    | Some (_, v) when shared_cache v ->
        if not (List.mem path !(env.config.warned)) then begin
          env.config.warned := path :: !(env.config.warned);
          log_quietly env.config `Warn
            ("page " ^ path ^ " renders a Live.make under a shared cache rule (" ^ v
           ^ "); it is sent with private, no-store")
        end;
        Async.return { resp with headers = set_header ("cache-control", "private, no-store") resp.headers }
    | _ -> Async.return resp

let keeps env (rules : rules) (r : request) ~status =
  Option.is_some rules.keep && status = 200
  && (match r.meth with `GET | `HEAD -> true | _ -> false)
  && Option.is_none env.form && Option.is_none env.config.dev && not env.config.prerendering

let kept_key env (r : request) =
  String.concat "\n"
    [
      string_of_int env.config.id;
      env.build;
      r.target;
      (match env.navigate with None -> "" | Some keys -> "navigate " ^ String.concat " " keys);
      (if env.overlay then "overlay" else "");
    ]

let with_nonce (page : Kept.page) =
  match page.nonce with
  | None -> Some page
  | Some old ->
      Option.map
        (fun nonce ->
          let swap text =
            let b = Bytes.of_string text and n = String.length old in
            let rec go from =
              match Multipart.find text old from with
              | Some i ->
                  Bytes.blit_string nonce 0 b i n;
                  go (i + n)
              | None -> Bytes.unsafe_to_string b
            in
            go 0
          in
          { page with headers = List.map (fun (k, v) -> (k, swap v)) page.headers; body = swap page.body })
        (Host.random_hex 16)

let kept_render env ~path ~key ~max_age fresh =
  let since = Kept.generation () and watch = env.watch in
  let needs_nonce = Option.is_some env.config.csp && env.navigate = None in
  let nonce = if needs_nonce then Host.random_hex 16 else None in
  if needs_nonce && Option.is_none nonce then watch.failed <- true;
  watch.on <- true;
  let sleep seconds =
    Async.map (fun () -> if watch.on then watch.failed <- true) (env.sleep seconds)
  in
  Async.map
    (fun (resp : response) ->
      watch.on <- false;
      let keep body =
        if watch.read || !(env.live_used) then begin
          if not (List.mem ("keep " ^ path) !(env.config.warned)) then begin
            env.config.warned := ("keep " ^ path) :: !(env.config.warned);
            log_quietly env.config `Warn
              ("page " ^ path
             ^ " reads the request (a header, a cookie, the session or live data) under a keep rule; it is not kept")
          end;
          Kept.remove key
        end
        else if not watch.failed then
          if
            not
              (Kept.add ~limit:env.config.keep_bytes ~since ?max_age key ~path
                 ~queries:(List.map (fun (name, input) -> (name, Json.to_key input)) !(env.context.queries))
                 { headers = resp.headers; body; nonce })
          then Kept.remove key
      in
      match resp with
      | { status = 200; body = String body; _ } ->
          keep body;
          resp
      | { status = 200; body = Fixed { length; write }; _ } ->
          let body = fixed_to_string ~length write in
          keep body;
          { resp with body = String body }
      | _ -> resp)
    (fresh { env with keeping = true; sleep; nonce })

let serve_page env (r : request) ~path ~query ~status ~(rules : rules) ~guards
    ~(load : unit -> (plan, stop) result Async.t) ~(fallback : fallback) =
  let page_or_error a = Async.map (fun resp -> Respond resp) a in
  Async.bind (run_guards env guards) (function
    | Error stop -> page_or_error (stopped env fallback path stop)
    | Ok () -> (
        let headers = rule_cache rules (html_headers rules.headers []) in
        let headers = if status = 200 then headers else set_header no_store_header headers in
        let fresh env =
          Async.bind (run_load env load) (function
            | Error stop -> stopped env fallback path stop
            | Ok plan ->
                let overlay =
                  match (plan.overlay, env.navigate) with
                  | Some page, Some sent when env.overlay && shared sent plan.layers > 0 -> Some page
                  | _ -> None
                in
                Async.bind
                  (show ~overlay:(Option.is_some overlay) env ~status ~headers ~fallback plan.layers (fun () ->
                       Option.value overlay ~default:plan.page))
                  (live_checked env fallback ~path))
        in
        match prerendered_file env rules r ~path ~query with
        | Some (root, file) -> Async.return (File { root; path = file; headers })
        | None when not (keeps env rules r ~status) -> page_or_error (fresh env)
        | None -> (
            let key = kept_key env r in
            let max_age = Option.bind rules.keep (fun keep -> keep.max_age) in
            let render () = kept_render env ~path ~key ~max_age fresh in
            match Option.bind (Kept.find key) (fun (page, stale) -> Option.map (fun page -> (page, stale)) (with_nonce page)) with
            | Some ({ headers; body; _ }, stale) ->
                if stale then
                  Async.on_settled (env.sleep 0.) (fun _ ->
                      Async.on_result (Async.guard render ()) (function
                        | Ok { body = Fixed { write; _ }; _ } -> discard write
                        | Ok _ -> ()
                        | Error message -> log_quietly env.config `Error message));
                reply { status; headers; body = String body }
            | None -> page_or_error (render ()))))

let is_form ct =
  Server.media_type ct = Some "application/x-www-form-urlencoded" || Option.is_some (Option.bind ct Multipart.boundary)

let form_post env (App a) (r : request) ~path ~segments ~query ~allowed =
  let page_or_error a = Async.map (fun resp -> Respond resp) a in
  match a.find `GET segments (Router.query r.target) with
  | Router.Found found -> (
      match a.resolve env.context found with
      | exception e -> page_or_error (fail_page env a.missing (Host.exn_to_string e))
      | Handler _ -> reply (method_not_allowed allowed)
      | Page { rules; guards; load; fallback } ->
          let plain status message = plain status message rules.headers in
          if not (Server.trusted_origin ?origins:env.config.origins r.header) then reply (plain 403 "Forbidden")
          else
            Async.bind (run_guards env guards) (function
              | Error stop -> page_or_error (stopped env fallback path stop)
              | Ok () ->
                  let multipart = Option.bind (r.header "content-type") Multipart.boundary in
                  let limit = match multipart with Some _ -> Server.upload_limit () | None -> Server.max_body in
                  Async.bind (r.body ~limit) (function
                    | Error `Too_large -> reply (plain 413 "Request Too Large")
                    | Ok body -> (
                        let fields =
                          match multipart with
                          | Some boundary -> Multipart.parse ~boundary body
                          | None -> Ok (List.map (fun (k, v) -> (k, Form_core.Text v)) (Router.query ("?" ^ body)))
                        in
                        let text fields name =
                          List.find_map (function k, Form_core.Text v when String.equal k name -> Some v | _ -> None) fields
                        in
                        match fields with
                        | Error _ -> reply (plain 400 "Bad Request")
                        | Ok fields -> (
                        match text fields "_yuka_action" with
                        | None -> reply (method_not_allowed allowed)
                        | Some name -> (
                            match Server.find_form name with
                            | None -> reply (plain 404 "Not Found")
                            | Some { Server.run; _ } ->
                                let key = Option.value (text fields "_yuka_key") ~default:"" in
                                let values =
                                  List.filter (fun (k, _) -> k <> "_yuka_action" && k <> "_yuka_key") fields
                                in
                                let unprocessable errors =
                                  serve_page { env with form = Some (name, key, Form_core.texts values, errors) } r ~path ~query
                                    ~status:422 ~rules ~guards:[] ~load ~fallback
                                in
                                let context = env.context in
                                let answer =
                                  timed env
                                    (fun () ->
                                      match run context values with
                                      | a -> a
                                      | exception e -> Async.failed (Host.exn_to_string e))
                                    ()
                                    (fun request seconds st ->
                                      let status =
                                        match st with
                                        | Async.Done (Server.Saved _) -> 303
                                        | Async.Done (Server.Unprocessable _) -> 422
                                        | Async.Failed m when Option.is_some (Server.rejection m) -> 422
                                        | _ -> 500
                                      in
                                      Types.Action { request; name; seconds; status })
                                in
                                recover_with env.config ~last:(fun () -> Respond (internal_error ()))
                                  (Async.bind answer (function
                                    | Server.Saved location ->
                                        let location = Option.value location ~default:(Site.join env.config.base (path ^ query_suffix query)) in
                                        if Server.local_location ?origins:env.config.origins ~host:(r.header "host") location then
                                          reply
                                            (empty 303
                                               (merge_headers [ rules.headers; [ ("location", location); no_store_header ] ]))
                                        else
                                          page_or_error
                                            (fail_page env a.missing ("form " ^ name ^ " redirect to " ^ String.escaped location
                                               ^ " is not a path on this site"))
                                    | Server.Unprocessable errors -> unprocessable errors))
                                  (fun m ->
                                    match Server.rejection m with
                                    | Some shown -> unprocessable [ (None, shown) ]
                                    | None -> page_or_error (fail_page env a.missing m))))))))
  | _ -> reply (method_not_allowed allowed)

let refusal headers level =
  reply
    (empty 204
       (navigation_vary (merge_headers [ headers; [ ("yuka-prefetch", Prefetch.name level); no_store_header ] ])))

let speculation_refusal headers =
  reply (empty 503 (add_vary "Sec-Purpose" (navigation_vary (merge_headers [ headers; [ no_store_header ] ]))))

let sf_key k =
  k <> ""
  && (match k.[0] with 'a' .. 'z' | '*' -> true | _ -> false)
  && String.for_all (function 'a' .. 'z' | '0' .. '9' | '_' | '-' | '.' | '*' -> true | _ -> false) k

let speculative (r : request) =
  let dest = match r.header "sec-fetch-dest" with Some d -> Some (String.trim d) | None -> None in
  match (r.header "sec-purpose", dest) with
  | Some v, Some "document" -> (
      match String.split_on_char ';' (String.trim v) with
      | "prefetch" :: params ->
          List.for_all
            (fun p ->
              let p = String.trim p in
              match String.index_opt p '=' with
              | None -> sf_key p
              | Some i -> sf_key (String.sub p 0 i) && i + 1 < String.length p && not (String.contains p ','))
            params
      | _ -> false)
  | _ -> false

let route env (App a) (r : request) ~path ~raw ~query =
  let segments = List.map (Router.decode ~plus:false) raw in
  let suffix = query_suffix query in
  let page_or_error a = Async.map (fun resp -> Respond resp) a in
  let refuse (rules : rules) level = refusal rules.headers level in
  let found =
    match env.emit with
    | None -> a.find r.meth segments (Router.query r.target)
    | Some emit ->
        let start = Host.clock () in
        let found = a.find r.meth segments (Router.query r.target) in
        emit (Types.Route { request = env.context; seconds = Host.clock () -. start });
        found
  in
  match found with
  | Router.Redirect { location; kind } ->
      reply
        (empty
           (match kind with `Permanent -> 308 | `Temporary -> 307)
           [ ("location", Site.join env.config.base location ^ suffix) ])
  | Router.Missing -> page_or_error (not_found_page env a.missing path)
  | Router.Wrong_method ms -> (
      match r.meth with
      | `OPTIONS -> reply (empty 204 [ ("allow", allow ms) ])
      | `POST when List.mem `GET ms && is_form (r.header "content-type") ->
          form_post env (App a) r ~path ~segments ~query ~allowed:(allow ms)
      | _ -> reply (method_not_allowed (allow ms)))
  | Router.Found found -> (
      match a.resolve env.context found with
      | exception e -> page_or_error (fail_page env a.missing (Host.exn_to_string e))
      | Page { rules; _ }
        when Option.fold ~none:false
               ~some:(fun v -> Prefetch.rank (Prefetch.trigger v) > Prefetch.rank rules.prefetch)
               (r.header "yuka-prefetch") ->
          refuse rules rules.prefetch
      | Handler { rules; _ } when Option.is_some (r.header "yuka-prefetch") -> refuse rules `Off
      | Page { rules; _ } when Prefetch.rank `Hover > Prefetch.rank rules.prefetch && speculative r ->
          speculation_refusal rules.headers
      | Handler { rules; _ } when speculative r -> speculation_refusal rules.headers
      | Page { rules; guards; load; fallback } ->
          serve_page env r ~path ~query ~status:200 ~rules ~guards ~load ~fallback
      | Handler { rules; action; cross_origin; guards; run } ->
          let safe = match r.meth with `GET | `HEAD | `OPTIONS -> true | _ -> false in
          if (not safe) && (not cross_origin) && not (Server.trusted_origin ?origins:env.config.origins r.header)
          then reply (plain 403 "Forbidden" [])
          else
          page_or_error
            (Async.bind (run_guards env guards) (function
              | Error stop -> stopped env a.missing path stop
              | Ok () ->
                    let ran =
                      match run () with
                      | resp -> Async.map (fun x -> Ok x) resp
                      | exception e -> Async.return (Error (Host.exn_to_string e))
                    in
                    recover env
                      (Async.bind ran (function
                        | Error m -> fail_page env a.missing m
                        | Ok (resp : response) ->
                            let merged = merge_headers [ rules.headers; resp.headers ] in
                            let headers =
                              if action then set_header no_store_header merged
                              else if resp.status < 200 || resp.status > 299 then
                                if has_header "cache-control" resp.headers then merged
                                else set_header no_store_header merged
                              else rule_cache rules merged
                            in
                            Async.return { resp with headers }))
                      (fail_page env a.missing))))

let dev_events ~log ~state ~sleep write =
  let result, resolve, _ = Async.make () in
  let rec step last idle =
    match state () with
    | exception e ->
        (try log `Error ("Yuka dev: cannot read the dev state: " ^ Host.exn_to_string e) with _ -> ());
        resolve ()
    | now ->
    let message =
      if not (String.equal now last) then Some ("data: " ^ now ^ "\n\n")
      else if idle >= 60 then Some ": ping\n\n"
      else None
    in
    match message with
    | None -> wait now (idle + 1)
    | Some m -> (
        match write m with
        | sent ->
            Async.on_settled sent (function
              | Async.Done () -> wait now 1
              | Async.Failed _ | Async.Pending -> resolve ())
        | exception _ -> resolve ())
  and wait last idle = Async.on_settled (sleep 0.25) (fun _ -> step last idle) in
  step "" 0;
  result

let bad_header (name, value) =
  let bad c = c = '\r' || c = '\n' || c = '\000' in
  name = "" || String.exists bad name || String.exists bad value

let checked_headers config outcome =
  let headers = match outcome with Respond r -> r.headers | File f -> f.headers | Upgrade _ -> [] in
  match List.find_opt bad_header headers with
  | None -> outcome
  | Some (name, _) ->
      log_quietly config `Error ("response header " ^ String.escaped name ^ " holds CR, LF or NUL; answered 500");
      Respond (internal_error ())

let server_timing timing outcome =
  let entry = function
    | Types.Route { seconds; _ } -> Some ("route", seconds)
    | Guards { seconds; _ } -> Some ("guard", seconds)
    | Loaders { seconds; _ } -> Some ("loader", seconds)
    | Action { seconds; _ } -> Some ("action", seconds)
    | Render_end { seconds; _ } -> Some ("render", seconds)
    | Render_start _ | Stream_end _ | Live_connect _ | Publish _ -> None
  in
  match timing with
  | None -> outcome
  | Some events -> (
      match List.filter_map entry (List.rev !events) with
      | [] -> outcome
      | entries -> (
          let header =
            ( "server-timing",
              String.concat ", " (List.map (fun (n, s) -> Printf.sprintf "%s;dur=%.3f" n (s *. 1000.)) entries) )
          in
          match outcome with
          | Respond r -> Respond { r with headers = r.headers @ [ header ] }
          | File f -> File { f with headers = f.headers @ [ header ] }
          | Upgrade _ -> outcome))

let with_added ~live added outcome =
  let cookies, others = List.partition (fun (n, _) -> same_name n "set-cookie") added in
  let vary, others = List.partition (fun (n, _) -> same_name n "vary") others in
  let controls headers = List.filter_map (fun (n, v) -> if same_name n "cache-control" then Some v else None) headers in
  let restricted v =
    let v = String.lowercase_ascii v in
    mentions v "no-store" || mentions v "private"
  in
  let join headers =
    let strict = List.exists restricted (controls headers) in
    let others = if strict then List.filter (fun (n, _) -> not (same_name n "cache-control")) others else others in
    let headers = merge_headers [ headers; others ] @ cookies in
    let headers = List.fold_left (fun headers (_, value) -> add_vary value headers) headers vary in
    let controls = controls headers in
    if (cookies <> [] && not (List.exists restricted controls)) || (live && List.exists shared_cache controls) then
      set_header ("cache-control", "private, no-store") headers
    else headers
  in
  match outcome with
  | _ when added = [] -> outcome
  | Respond r -> Respond { r with headers = join r.headers }
  | File f -> File { f with headers = join f.headers }
  | Upgrade _ -> outcome

let live_answer env (r : request) =
  match r.meth with
  | `GET ->
      if not (Server.trusted_origin ?origins:env.config.origins r.header) then reply (plain 403 "Forbidden" [])
      else if (match r.header "upgrade" with Some u -> String.lowercase_ascii u <> "websocket" | None -> true) then
        reply (plain 426 "Upgrade Required" [ ("upgrade", "websocket") ])
      else (
        match r.session () with
        | None ->
            log_quietly env.config `Error
              "live socket refused: the request has no session; the live socket needs session middleware";
            reply (plain 500 "Internal Server Error" [])
        | Some session ->
            let context = { env.context with session = (fun () -> Some session) } in
            Async.return
              (Upgrade
                 (fun c ->
                   let finished =
                     Live_server.run ~node:env.node ~sleep:env.sleep context ~verify_csrf:r.verify_csrf
                       ~token:r.csrf_token c
                   in
                   (match env.emit with
                   | Some emit when List.exists (fun (x : Live_server.conn) -> x.c == c) env.node.conns ->
                       emit (Types.Live_connect { request = context; sockets = List.length env.node.conns })
                   | _ -> ());
                   finished)))
  | _ -> reply (method_not_allowed "GET")

let handle ?(node = Live_server.main ()) config (App a as app) ~sleep ~exists (sent : request) =
  Scheduler.seal ();
  let inside = Site.strip config.base sent.target in
  let r = match inside with Some target -> { sent with target } | None -> sent in
  let path, query = Router.split_target r.target in
  Live_server.use_log node (log config);
  Live_server.use_events node config.on_event;
  let watch = { on = false; read = false; failed = false } in
  let watched f x =
    if watch.on then watch.read <- true;
    f x
  in
  let timing = match config.dev with Some _ -> Some (ref []) | None -> None in
  let emit =
    match (config.on_event, timing) with
    | None, None -> None
    | handler, timing ->
        Some
          (fun event ->
            Option.iter (fun t -> t := event :: !t) timing;
            match handler with
            | Some f ->
                let on = watch.on in
                watch.on <- false;
                (try f event with e -> log_quietly config `Error ("on_event raised: " ^ Host.exn_to_string e));
                watch.on <- on
            | None -> ())
  in
  let live_used = ref false in
  let added = ref [] and answered = ref false in
  let rec context : Types.context =
    {
      meth = r.meth;
      path;
      target = r.target;
      header = watched r.header;
      body = r.body;
      session = watched r.session;
      log =
        (fun level message ->
          (match level with `Error when watch.on -> watch.failed <- true | _ -> ());
          log_quietly config level message);
      live =
        (fun name key ->
          live_used := true;
          Live_server.ssr_state ~sleep node context name key);
      backend = Some r.backend;
      invalidated = ref [];
      queries = ref [];
      base = config.base;
      add_header =
        watched (fun (name, value) ->
            if !answered then
              log_quietly config `Warn
                ("Request.add_header " ^ String.escaped name ^ " on " ^ path ^ " after the head of the answer; not sent")
            else added := (name, value) :: !added);
    }
  in
  let env =
    {
      config;
      sleep;
      head_only = (match r.meth with `HEAD -> true | _ -> false);
      bot =
        (match r.header "user-agent" with
        | Some agent ->
            let agent = String.lowercase_ascii agent in
            List.exists (mentions agent) config.bots
        | None -> false);
      navigate =
        (match r.header "yuka-navigate" with
        | Some v -> Some (List.filter (fun k -> k <> "") (String.split_on_char ' ' v))
        | None -> None);
      overlay = r.header "yuka-overlay" = Some "1";
      build = build_id config (App a);
      prefetch = a.prefetch;
      current = Site.join config.base path;
      route = Site.join config.base (path ^ query_suffix query);
      root_headers = a.headers;
      exists;
      form = None;
      csrf =
        Some
          (fun () ->
            let token = r.csrf_token () in
            if token = None then
              log_quietly config `Error
                "page with a Live.make: the request has no session; live data needs session middleware";
            token);
      context;
      node;
      live_used;
      emit;
      watch;
      keeping = false;
      nonce = None;
    }
  in
  let parts = String.split_on_char '/' path in
  let raw = Router.split_path path in
  let public =
    List.find_map
      (fun (prefix, dir) ->
        match strip_prefix prefix raw with
        | Some rest -> Some (dir, rest)
        | _ -> None)
      config.public
  in
  let static serve = if Option.is_some (r.header "yuka-prefetch") then refusal [] `Off else serve () in
  let routed () =
    match (inside, parts, public) with
    | None, _, _ -> Async.map (fun x -> Respond x) (not_found_page env a.missing path)
    | Some _, _, _ when config.base <> "" && String.equal (fst (Router.split_target sent.target)) (config.base ^ "/") ->
        reply (empty 308 [ ("location", config.base ^ query_suffix query) ])
    | Some _, "" :: "_yuka" :: _, _ -> (
        match (List.tl raw, config.dev) with
        | [ "dev" ], Some dev -> (
            let headers = [ ("content-type", "text/event-stream"); ("cache-control", "no-store") ] in
            match r.meth with
            | `GET ->
                reply
                  {
                    status = 200;
                    headers;
                    body = Stream (dev_events ~log:(log config) ~state:dev.state ~sleep);
                  }
            | `HEAD -> reply { status = 200; headers; body = String "" }
            | _ -> reply (method_not_allowed "GET, HEAD"))
        | raw, _ ->
        match raw with
        | "action" :: rest -> action env r rest
        | [ "csrf" ] -> csrf_answer env r
        | [ "live" ] -> live_answer env r
        | "css" :: rest when config.css <> [] ->
            static (fun () ->
                match r.meth with
                | `GET | `HEAD -> (
                    match match file_path rest with Some f -> List.assoc_opt f config.css | None -> None with
                    | Some text ->
                        reply
                          {
                            status = 200;
                            headers =
                              [ ("content-type", "text/css; charset=utf-8"); ("cache-control", immutable.control) ];
                            body = String text;
                          }
                    | None -> reply (asset_miss ()))
                | _ -> reply (method_not_allowed "GET, HEAD"))
        | "img" :: rest -> (
            match config.images with
            | None -> reply (asset_miss ())
            | Some dir -> static (fun () -> serve_file r.meth ~root:dir ~headers:[ ("cache-control", immutable.control) ] rest))
        | "app" :: rest -> (
            match config.assets with
            | None -> reply (asset_miss ())
            | Some assets ->
                static (fun () ->
                    let headers =
                      match file_path rest with
                      | Some p when assets.immutable p -> [ ("cache-control", immutable.control) ]
                      | _ -> [ ("cache-control", no_cache.control) ]
                    in
                    serve_file r.meth ~root:assets.dir ~headers rest))
        | _ -> reply (asset_miss ()))
    | Some _, "" :: _, Some (dir, rest) -> static (fun () -> serve_file r.meth ~root:dir ~headers:[] rest)
    | Some _, "" :: _, None when String.contains path '\\' ->
        Async.map (fun x -> Respond x) (not_found_page env a.missing path)
    | Some _, "" :: rest, None ->
        let canonical = Site.join config.base ("/" ^ String.concat "/" raw) in
        let trailing = List.exists (fun s -> s = "") rest && rest <> [ "" ] in
        if trailing then
          let suffix = query_suffix query in
          reply (empty 308 [ ("location", canonical ^ suffix) ])
        else route env app r ~path ~raw ~query
    | Some _, _, _ -> Async.map (fun x -> Respond x) (not_found_page env a.missing path)
  in
  let run () =
    match (inside, config.before) with
    | Some _, Some before ->
        Async.bind (before context) (function Some response -> reply response | None -> routed ())
    | _ -> routed ()
  in
  let bodyless = function
    | Respond ({ body = String text; _ } as r) when env.head_only ->
        let headers =
          if has_header "content-length" r.headers then r.headers
          else r.headers @ [ ("content-length", string_of_int (String.length text)) ]
        in
        Respond { r with headers; body = String "" }
    | Respond ({ body = Fixed { length; write }; _ } as r) when env.head_only ->
        discard write;
        let headers =
          if has_header "content-length" r.headers then r.headers
          else r.headers @ [ ("content-length", string_of_int length) ]
        in
        Respond { r with headers; body = String "" }
    | Respond ({ body = Stream _; _ } as r) when env.head_only ->
        Respond { r with body = Stream (fun _ -> Async.return ()) }
    | File { root; path; headers } when env.head_only ->
        if exists ~root ~path then Respond (empty 200 headers)
        else Respond { (asset_miss ()) with body = String "" }
    | outcome -> outcome
  in
  let last () = Respond (internal_error ()) in
  let answer =
    match run () with
    | a ->
        recover_with config ~last a (fun m ->
            log config `Error m;
            reply (internal_error ()))
    | exception e ->
        log_quietly config `Error (Host.exn_to_string e);
        Async.return (last ())
  in
  Async.map
    (fun o ->
      answered := true;
      (match o with
      | Upgrade _ when !added <> [] ->
          log_quietly config `Warn "headers added to the request are not sent with the live socket upgrade"
      | _ -> ());
      checked_headers config (server_timing timing (with_added ~live:!(env.live_used) (List.rev !added) (bodyless o))))
    answer

module type ADAPTER = sig
  type request
  type reply

  val meth : request -> Router.meth
  val target : request -> string
  val header : request -> string -> string option
  val body : request -> limit:int -> string option Async.t
  val session : request -> string option
  val csrf_token : request -> string option
  val verify_csrf : request -> string -> bool Async.t
  val respond : response -> reply Async.t
  val file : request -> root:string -> path:string -> headers:(string * string) list -> reply Async.t
  val exists : root:string -> path:string -> bool
  val upgrade : request -> (Live_server.connection -> unit Async.t) -> reply Async.t
  val sleep : float -> unit Async.t
end

module Make (Backend : ADAPTER) = struct
  type Types.backend += Request of Backend.request

  let backend_request (c : Types.context) = match c.backend with Some (Request r) -> Some r | _ -> None

  let handler ?node config app (req : Backend.request) =
    let view =
      {
        meth = Backend.meth req;
        target = Backend.target req;
        header = Backend.header req;
        body = Server.read_once (Backend.body req);
        session = (fun () -> Backend.session req);
        csrf_token = (fun () -> Backend.csrf_token req);
        verify_csrf = Backend.verify_csrf req;
        backend = Request req;
      }
    in
    Async.bind (handle ?node config app ~sleep:Backend.sleep ~exists:Backend.exists view) (function
      | Respond r -> Backend.respond r
      | File { root; path; headers } -> Backend.file req ~root ~path ~headers
      | Upgrade run -> Backend.upgrade req run)
end

let prerender_seeds (App a) = a.prerender
let prerender_target config path = Site.join config.base path
let prerender_path config target = Site.strip config.base target

let prerenderable config (App a) target =
  let path, _ = Router.split_target target in
  let raw = Router.split_path path in
  let served =
    (match raw with "_yuka" :: _ -> true | _ -> false)
    || List.exists (fun (prefix, _) -> Option.is_some (strip_prefix prefix raw)) config.public
  in
  (not served)
  &&
  match a.find `GET (List.map (Router.decode ~plus:false) raw) [] with
  | Router.Found found -> (
      match a.resolve { (Server.empty_context ()) with path; target } found with
      | Page { rules; _ } | Handler { rules; _ } -> rules.prerender
      | exception _ -> false)
  | _ -> false

let char_ref name =
  match name with
  | "amp" -> Some 38
  | "lt" -> Some 60
  | "gt" -> Some 62
  | "quot" -> Some 34
  | "apos" -> Some 39
  | _ when String.length name > 2 && name.[0] = '#' && (name.[1] = 'x' || name.[1] = 'X') ->
      int_of_string_opt ("0x" ^ String.sub name 2 (String.length name - 2))
  | _ when String.length name > 1 && name.[0] = '#' ->
      let digits = String.sub name 1 (String.length name - 1) in
      if String.for_all (fun c -> c >= '0' && c <= '9') digits then int_of_string_opt digits else None
  | _ -> None

let entity text =
  let n = String.length text in
  let b = Buffer.create n in
  let rec go i =
    if i < n then
      let next =
        if text.[i] <> '&' then None
        else
          match String.index_from_opt text i ';' with
          | Some j -> (
              match char_ref (String.sub text (i + 1) (j - i - 1)) with
              | Some code when Uchar.is_valid code -> Some (Uchar.of_int code, j + 1)
              | _ -> None)
          | None -> None
      in
      match next with
      | Some (u, after) ->
          Buffer.add_utf_8_uchar b u;
          go after
      | None ->
          Buffer.add_char b text.[i];
          go (i + 1)
  in
  go 0;
  Buffer.contents b

let links html =
  let marker = "href=\"" in
  let n = String.length marker in
  let rec scan from acc =
    match Server.find_from html marker from with
    | None -> List.rev acc
    | Some i -> (
        let start = i + n in
        match String.index_from_opt html start '"' with
        | None -> List.rev acc
        | Some stop ->
            let raw = entity (String.sub html start (stop - start)) in
            let path, _ = Router.split_target raw in
            let local =
              String.length path > 0 && path.[0] = '/'
              && not (String.length path > 1 && (path.[1] = '/' || path.[1] = '\\'))
            in
            let acc = if local && not (List.mem path acc) then path :: acc else acc in
            scan (stop + 1) acc)
  in
  scan 0 []

let sitemap_text site paths =
  let b = Buffer.create 256 in
  Buffer.add_string b
    "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<urlset xmlns=\"http://www.sitemaps.org/schemas/sitemap/0.9\">\n";
  List.iter
    (fun path ->
      Buffer.add_string b "<url><loc>";
      String.iter
        (function
          | '&' -> Buffer.add_string b "&amp;"
          | '<' -> Buffer.add_string b "&lt;"
          | '>' -> Buffer.add_string b "&gt;"
          | '"' -> Buffer.add_string b "&quot;"
          | '\'' -> Buffer.add_string b "&apos;"
          | c when c <= ' ' || c >= '\127' -> Buffer.add_string b (Printf.sprintf "%%%02X" (Char.code c))
          | c -> Buffer.add_char b c)
        (site ^ path);
      Buffer.add_string b "</loc></url>\n")
    paths;
  Buffer.add_string b "</urlset>\n";
  Buffer.contents b

let sitemap ~site =
  let site = if String.ends_with ~suffix:"/" site then String.sub site 0 (String.length site - 1) else site in
  let after n s = String.sub s n (String.length s - n) in
  let port = function
    | "" -> true
    | rest ->
        let digits = after 1 rest in
        rest.[0] = ':'
        && String.for_all (function '0' .. '9' -> true | _ -> false) digits
        && (match int_of_string_opt digits with Some n -> n > 0 && n < 65536 | None -> false)
  in
  let authority text =
    let name, rest, allowed =
      match String.index_opt text ']' with
      | Some i when text.[0] = '[' ->
          (String.sub text 1 (i - 1), after (i + 1) text, function '0' .. '9' | 'a' .. 'f' | 'A' .. 'F' | ':' | '.' -> true | _ -> false)
      | _ ->
          let i = Option.value (String.index_opt text ':') ~default:(String.length text) in
          ( String.sub text 0 i,
            after i text,
            function '?' | '#' | '/' | '\\' | '@' | '[' | ']' -> false | c -> c > ' ' && c < '\127' )
    in
    name <> "" && String.for_all allowed name && port rest
  in
  let origin prefix = String.starts_with ~prefix site && authority (after (String.length prefix) site) in
  if origin "https://" || origin "http://" then Ok (sitemap_text site)
  else Error (Printf.sprintf "Yuka.Server.Prerender.sitemap: site %S is not an http or https origin" site)

let missing_page config (App a) ~sleep =
  let config = prerendering config in
  let env =
    {
      config;
      sleep;
      head_only = false;
      bot = false;
      navigate = None;
      overlay = false;
      build = build_id config (App a);
      prefetch = a.prefetch;
      current = "";
      route = Site.join config.base "/404.html";
      root_headers = a.headers;
      exists = (fun ~root:_ ~path:_ -> false);
      form = None;
      csrf = None;
      context = { (Server.empty_context ()) with base = config.base };
      node = Live_server.main ();
      live_used = ref false;
      emit = None;
      watch = { on = false; read = false; failed = false };
      keeping = false;
      nonce = None;
    }
  in
  not_found_page env a.missing "/404.html"
