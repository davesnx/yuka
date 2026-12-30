Server output errors point into Routes.ml

  $ gen () { cat > Routes.ml; yuka routes --server --shared-module Shared.Routes --source Routes.ml > out.ml; }
  $ flat () { awk '{ top = /^[^ ]/; $1 = $1; printf "%s%s", (NR == 1 ? "" : top ? "\n" : " "), $0 } END { print "" }' "$@"; }

not_found under a layout that takes a loader result

  $ gen <<'EOF'
  > Router.make
  >   [
  >     Router.group ~path:"/issue/:id<string>" ~loader:Loaders.issue ~layout:Layouts.issue
  >       ~not_found:Pages.missing
  >       [ Router.route Issue ~path:"/" ~page:Pages.issue ];
  >   ]
  > EOF
  File "Routes.ml", line 4, characters 17-30:
  Error: not_found here renders inside the layout at line 3, which takes a loader result; declare not_found on a node above the loader
  [1]

error under a layout below a loader

  $ gen <<'EOF'
  > Router.make ~layout:Layouts.root
  >   [
  >     Router.group ~path:"/issue/:id<string>" ~loader:Loaders.issue
  >       [
  >         Router.group ~path:"/edit" ~layout:Layouts.edit ~error:Pages.error
  >           [ Router.route Edit ~path:"/" ~page:Pages.edit ];
  >       ];
  >   ]
  > EOF
  File "Routes.ml", line 5, characters 63-74:
  Error: error here renders inside the layout at line 5, which takes a loader result; declare error on a node above the loader
  [1]

not_found below a loader but outside data layouts is fine

  $ gen <<'EOF'
  > Router.make ~layout:Layouts.root
  >   [
  >     Router.group ~path:"/issue/:id<string>" ~loader:Loaders.issue ~not_found:Pages.missing
  >       [ Router.route Issue ~path:"/" ~page:Pages.issue ];
  >   ]
  > EOF
  $ flat out.ml | grep -o 'not_found = [^;]*;'
  not_found = Yuka.Server.Generated.default_not_found;
  not_found = ((fun yuka_path -> Pages.missing ~id:yuka_arg_id ~path:yuka_path ()));

not_found gets the params of the path of its node and ~path, so no param
there can be named path

  $ gen <<'EOF'
  > Router.make
  >   [
  >     Router.group ~path:"/t/:path<string>" ~not_found:Pages.missing
  >       [ Router.route T ~path:"/" ~page:Pages.t ];
  >   ]
  > EOF
  File "Routes.ml", line 3, characters 53-66:
  Error: not_found takes ~path, so no param of its path can be named path
  [1]

A fallback inside a param group with a layout is built in the arm, where
the param is bound

  $ gen <<'EOF'
  > Router.make
  >   [
  >     Router.group ~path:"/t/:team<string>" ~layout:Layouts.team
  >       [
  >         Router.group ~path:"/x" ~not_found:NF.page
  >           [ Router.route X ~path:"/" ~page:Pages.x ];
  >       ];
  >   ]
  > EOF
  $ grep -c '^let yuka_fallback' out.ml
  1
  $ flat out.ml | grep -o 'let yuka_layer_0 = {[^}]*} in'
  let yuka_layer_0 = { Yuka.Server.Generated.key = (Stdlib.String.concat "/" ["L0"; Yuka.Router.encode yuka_arg_team]); wrap = (fun yuka_children -> Layouts.team ~team:yuka_arg_team ~children:yuka_children ()) } in
  $ flat out.ml | grep -o 'fallback = {[^}]*}; load ='
  fallback = { Yuka.Server.Generated.layers = [yuka_layer_0]; not_found = ((fun yuka_path -> NF.page ~team:yuka_arg_team ~path:yuka_path ())); error = Yuka.Server.Generated.default_error }; load =

A method node takes ~search as a route does: the handler gets the search
fields of the node and of the groups above it, after the path params

  $ gen <<'EOF'
  > Router.make
  >   [
  >     Router.group ~path:"/u/:id<string>" ~search:{ lang = optional string }
  >       [
  >         Router.get Item ~path:"/item" ~handler:Handlers.item
  >           ~search:{ q = optional string; page = default int 1 };
  >         Router.post Save ~path:"/item" ~handler:Handlers.save;
  >       ];
  >   ]
  > EOF
  $ flat out.ml | grep -o 'run = [^}]*[^ }]'
  run = ((fun () -> Handlers.item yuka_req ~id:yuka_arg_id ~lang:yuka_arg_lang ~q:yuka_arg_q ~page:yuka_arg_page))
  run = ((fun () -> Handlers.save yuka_req ~id:yuka_arg_id ~lang:yuka_arg_lang))

  $ gen <<'EOF'
  > Router.make
  >   [ Router.get Item ~path:"/u/:id<string>" ~handler:Handlers.item ~search:{ id = optional int } ]
  > EOF
  File "Routes.ml", line 2, characters 74-95:
  Error: label id is used twice in this branch (params, search fields and loader results share one set of labels)
  [1]

Router.get answers GET and HEAD and follows the cache rules; Router.post,
Router.put, Router.patch and Router.delete are never cached. ~cross_origin:true
skips the origin check

  $ gen <<'EOF'
  > Router.make
  >   [
  >     Router.get Item ~path:"/item" ~handler:Handlers.item;
  >     Router.post Hook ~path:"/hook" ~handler:Handlers.hook ~cross_origin:true;
  >     Router.put Put ~path:"/item" ~handler:Handlers.put;
  >     Router.patch Patch ~path:"/item" ~handler:Handlers.patch;
  >     Router.delete Delete ~path:"/item" ~handler:Handlers.delete;
  >   ]
  > EOF
  $ grep -E 'action =|cross_origin =' out.ml
            action = false;
            cross_origin = false;
            action = true;
            cross_origin = true;
            action = true;
            cross_origin = false;
            action = true;
            cross_origin = false;
            action = true;
            cross_origin = false;

Each method node on one path is its own route: find gives each one, and
any other method is Wrong_method with the methods of the path

  $ yuka routes --shared --source Routes.ml | flat | grep -o '"item"::\[\] -> .* _ -> Yuka.Router.Wrong_method \[[^]]*\]'
  "item"::[] -> (match meth with | `GET | `HEAD -> Yuka.Router.Found Item | `PUT -> Yuka.Router.Found Put | `PATCH -> Yuka.Router.Found Patch | `DELETE -> Yuka.Router.Found Delete | _ -> Yuka.Router.Wrong_method [`GET; `PUT; `PATCH; `DELETE]) | "hook"::[] -> (match meth with | `POST -> Yuka.Router.Found Hook | _ -> Yuka.Router.Wrong_method [`POST]

  $ gen <<'EOF'
  > Router.make [ Router.post Hook ~path:"/hook" ~handler:Handlers.hook ~cross_origin:yes ]
  > EOF
  File "Routes.ml", line 1, characters 82-85:
  Error: ~cross_origin must be true or false
  [1]

  $ gen <<'EOF'
  > Router.make [ Router.get Feed ~path:"/feed" ~handler:Handlers.feed ~cross_origin:true ]
  > EOF
  File "Routes.ml", line 1, characters 81-85:
  Error: Router.get has no argument ~cross_origin; its labelled arguments are ~path, ~handler, ~guard, ~search, ~headers, ~cache, ~prerender
  [1]

  $ gen <<'EOF'
  > Router.make [ Router.post Hook ~path:"/hook" ~handler:Handlers.hook ~cache:no_store ]
  > EOF
  File "Routes.ml", line 1, characters 75-83:
  Error: Router.post has no argument ~cache; its labelled arguments are ~path, ~handler, ~guard, ~search, ~cross_origin, ~headers
  [1]

A cache value is read with Yuka.Server opened

  $ gen <<'EOF'
  > Router.make ~cache:(public ~max_age:60 ()) [ Router.route A ~path:"/" ~page:Pages.a ]
  > EOF
  $ flat out.ml | grep 'cache'
  let yuka_rules_0 = Yuka.Server.Generated.rules ~headers:[] ~cache:((let open Yuka.Server in public ~max_age:60 ())[@warning "-33"]) ~prerender:false ()

Items before the tree go, as written, at the top of the server module; a
let in ~cache keeps its own value, and a punned label is a short path

  $ gen <<'EOF'
  > (* the pages *)
  > open Pages
  > 
  > let week = Yuka.Server.public ~max_age:604800 ()
  > let security = [ ("x-frame-options", "DENY") ]
  > 
  > let routes =
  >   Router.make ~not_found ~headers:security
  >     [ Router.route About ~path:"/about" ~page:about ~cache:week ]
  > EOF
  $ head -7 out.ml
  (* the pages *)
  open Pages
  
  let week = Yuka.Server.public ~max_age:604800 ()
  let security = [ ("x-frame-options", "DENY") ]
  
  let yuka_rules_0 =
  $ flat out.ml | grep -o -e '.*cache.*' -e 'not_found = [^;]*;' -e 'page = [^;]*;' -e '~headers:security ~prerender:\[.*'
  let yuka_rules_0 = Yuka.Server.Generated.rules ~headers:[security] ~cache:((let open Yuka.Server in week)[@warning "-33"]) ~prerender:false ()
  not_found = (fun yuka_path -> not_found ~path:yuka_path ());
  page = (about ());
  ~headers:security ~prerender:[] ~pages:[yuka_rules_0] ~find:Shared.Routes.find ~resolve ~missing:yuka_fallback_0

The shared module leaves the items out

  $ yuka routes --shared --source Routes.ml | grep -c -e Pages -e week
  0
  [1]

The build id changes with the items before the tree

  $ grep -o 'build:"[0-9a-f]*"' out.ml > before
  $ sed 's/604800/86400/' Routes.ml > Routes.next && mv Routes.next Routes.ml
  $ yuka routes --server --shared-module Shared.Routes --source Routes.ml | grep -o 'build:"[0-9a-f]*"' > after
  $ cmp -s before after
  [1]

The binding of the tree is not copied, so an item named routes is the
user's value

  $ gen <<'EOF'
  > let routes = Pages.about
  > let routes = Router.make [ Router.route About ~path:"/about" ~page:routes ]
  > EOF
  $ head -2 out.ml
  let routes = Pages.about
  
  $ flat out.ml | grep -o 'page = [^;]*;'
  page = (routes ());

An overlay page gets the arguments of the page; a route without one has None

  $ gen <<'EOF'
  > Router.make
  >   [
  >     Router.group ~path:"/issue/:id<string>" ~loader:Loaders.issue
  >       [ Router.route Issue ~path:"/" ~page:Pages.issue ?overlay:Pages.issue_dialog ~search:{ tab = optional string } ];
  >     Router.route Home ~path:"/" ~page:Pages.home;
  >   ]
  > EOF
  $ flat out.ml | grep -o -e 'page = [^;]*;' -e 'overlay = [^}]*[^ }]'
  page = (Pages.issue ~id:yuka_arg_id ~tab:yuka_arg_tab ~issue:yuka_arg_issue ());
  overlay = (Some (Pages.issue_dialog ~id:yuka_arg_id ~tab:yuka_arg_tab ~issue:yuka_arg_issue ()))
  page = (Pages.home ());
  overlay = None

  $ gen <<'EOF'
  > Router.make
  >   [
  >     Router.group ~path:"/issue/:id<string>" ~loader:Loaders.issue
  >       [ Router.route Issue ~path:"/" ~page:Pages.issue ?overlay:issue ];
  >   ]
  > EOF
  $ flat out.ml | grep -o 'overlay = [^}]*[^ }]'
  overlay = (Some (issue ~id:yuka_arg_id ~issue:yuka_arg_issue ()))

A short attachment can have the name of a param, a search field, a loader
result or an argument: the names of the generated code start with yuka_

  $ gen <<'EOF'
  > Router.make
  >   [
  >     Router.group ~path:"/issue/:id<string>" ~loader:Loaders.issue
  >       [ Router.route Issue ~path:"/" ~page:issue ];
  >   ]
  > EOF
  $ flat out.ml | grep -o 'page = [^;]*;'
  page = (issue ~id:yuka_arg_id ~issue:yuka_arg_issue ());

  $ gen <<'EOF'
  > Router.make [ Router.route Issue ~path:"/issue/:id<string>" ~page:id ]
  > EOF
  $ flat out.ml | grep -o 'page = [^;]*;'
  page = (id ~id:yuka_arg_id ());

  $ gen <<'EOF'
  > Router.make ~layout:children [ Router.route A ~path:"/" ~page:Pages.a ]
  > EOF
  $ flat out.ml | grep 'wrap ='
  let yuka_layer_0 : Yuka.Server.Generated.layer = { Yuka.Server.Generated.key = "L0"; wrap = (fun yuka_children -> children ~children:yuka_children ()) }

  $ gen <<'EOF'
  > Router.make [ Router.route A ~path:"/" ~page:Pages.a ~guard:rules_0 ]
  > EOF
  $ grep 'guards =' out.ml
            guards = [(fun () -> rules_0 yuka_req)];

  $ gen <<'EOF'
  > Router.make [ Router.route A ~path:"/" ~page:yuka_page ]
  > EOF
  File "Routes.ml", line 1, characters 45-54:
  Error: ~page:yuka_page: names that start with yuka_ are for the generated code
  [1]

The label req is reserved

  $ gen <<'EOF'
  > Router.make [ Router.route A ~path:"/" ~page:Pages.a ~loader:Loaders.req ]
  > EOF
  File "Routes.ml", line 1, characters 61-72:
  Error: label req is reserved by the generated code
  [1]

The shared module must be a module path

  $ yuka routes --server --shared-module shared --source Routes.ml
  yuka routes: --shared-module takes a module path such as App.Routes, not "shared".
  usage: yuka routes --source FILE --shared
         yuka routes --source FILE --server --shared-module MODULE
  Read the route tree in FILE (Routes.ml) and print the shared module (--shared) or the server module (--server).
    --source FILE          The route file, Routes.ml
    --shared               Print the shared module: the route type, href and find
    --server               Print the server module: the app of the routes
    --shared-module MODULE The module path of the shared module, for --server
    -help                  Display this list of options
    --help                 Display this list of options
  [2]

~prefetch on make, group and route: the nearest one wins; a route with
none gets the default of Yuka. The app gets the rules of every page route,
not those of a method node such as Router.get

  $ gen <<'EOF'
  > Router.make ~prefetch:`Visible
  >   [
  >     Router.route A ~path:"/a" ~page:Pages.a;
  >     Router.group ~path:"/g" ~prefetch:`Off
  >       [
  >         Router.route B ~path:"/b" ~page:Pages.b;
  >         Router.route C ~path:"/c" ~page:Pages.c ~prefetch:`Hover;
  >         Router.route F ~path:"/f" ~page:Pages.f ~prefetch:`Trajectory;
  >         Router.get D ~path:"/d" ~handler:Handlers.d;
  >         Router.post E ~path:"/e" ~handler:Handlers.e;
  >       ];
  >   ]
  > EOF
  $ flat out.ml | grep -o -e '.*Generated.rules.*' -e 'rules = yuka[^;]*;' -e '~pages:[^]]*]'
  let yuka_rules_0 = Yuka.Server.Generated.rules ~headers:[] ~prefetch:`Visible ~prerender:false ()
  let yuka_rules_1 = Yuka.Server.Generated.rules ~headers:[] ~prefetch:`Off ~prerender:false ()
  let yuka_rules_2 = Yuka.Server.Generated.rules ~headers:[] ~prefetch:`Hover ~prerender:false ()
  let yuka_rules_3 = Yuka.Server.Generated.rules ~headers:[] ~prefetch:`Trajectory ~prerender:false ()
  rules = yuka_rules_0;
  rules = yuka_rules_1;
  rules = yuka_rules_2;
  rules = yuka_rules_3;
  rules = yuka_rules_1;
  rules = yuka_rules_1;
  ~pages:[yuka_rules_0; yuka_rules_1; yuka_rules_2; yuka_rules_3]

  $ gen <<'EOF'
  > Router.make
  >   [
  >     Router.route A ~path:"/a" ~page:Pages.a;
  >     Router.route B ~path:"/b" ~page:Pages.b ~prefetch:`Off;
  >   ]
  > EOF
  $ flat out.ml | grep -o -e '.*Generated.rules.*' -e '~pages:[^]]*]'
  let yuka_rules_0 = Yuka.Server.Generated.rules ~headers:[] ~prerender:false ()
  let yuka_rules_1 = Yuka.Server.Generated.rules ~headers:[] ~prefetch:`Off ~prerender:false ()
  ~pages:[yuka_rules_0; yuka_rules_1]

`Idle with a ~cache that has a max-age on the route or on a node above it,
or with a ~cache the generator cannot read (a let), is accepted

  $ gen <<'EOF'
  > let none = Yuka.Server.no_store
  > 
  > let routes =
  >   Router.make ~cache:(public ~max_age:60 ())
  >     [
  >       Router.route A ~path:"/a" ~page:Pages.a ~prefetch:`Idle;
  >       Router.group ~path:"/g" ~prefetch:`Idle
  >         [ Router.route B ~path:"/b" ~page:Pages.b ~cache:(private_cache ~max_age:5) ];
  >       Router.route C ~path:"/c" ~page:Pages.c ~cache:none ~prefetch:`Idle;
  >     ]
  > EOF
  $ flat out.ml | grep 'Generated.rules'
  let yuka_rules_0 = Yuka.Server.Generated.rules ~headers:[] ~cache:((let open Yuka.Server in public ~max_age:60 ())[@warning "-33"]) ~prefetch:`Idle ~prerender:false ()
  let yuka_rules_1 = Yuka.Server.Generated.rules ~headers:[] ~cache:((let open Yuka.Server in private_cache ~max_age:5) [@warning "-33"]) ~prefetch:`Idle ~prerender:false ()
  let yuka_rules_2 = Yuka.Server.Generated.rules ~headers:[] ~cache:((let open Yuka.Server in none)[@warning "-33"]) ~prefetch:`Idle ~prerender:false ()
