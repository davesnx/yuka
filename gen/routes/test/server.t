Server output errors point into Routes.ml

  $ gen () { cat > Routes.ml; yuka routes --server --shared-module Shared.Routes --source Routes.ml > out.ml; }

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
  $ grep 'not_found =' out.ml
      not_found = Yuka.Server.Generated.default_not_found;
              not_found = (fun path -> Pages.missing ~id ~path ());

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
  $ grep -c '^let fallback' out.ml
  1
  $ grep 'let layer_0' out.ml
        let layer_0 = { Yuka.Server.Generated.key = Stdlib.String.concat "/" [ "L0"; Yuka.Router.encode team ]; wrap = (fun children -> Layouts.team ~team ~children ()) } in
  $ grep -A 8 'fallback = {' out.ml
            fallback = {
              Yuka.Server.Generated.layers =
                [
                  layer_0;
                ];
              not_found = (fun path -> NF.page ~team ~path ());
              error = Yuka.Server.Generated.default_error;
            };
            load =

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
  $ grep -E 'run =' out.ml
            run = (fun () -> Handlers.item req ~id ~lang ~q ~page);
            run = (fun () -> Handlers.save req ~id ~lang);

  $ gen <<'EOF'
  > Router.make
  >   [ Router.get Item ~path:"/u/:id<string>" ~handler:Handlers.item ~search:{ id = optional int } ]
  > EOF
  File "Routes.ml", line 2, characters 74-95:
  Error: label id is used twice in this branch (params, search fields and loader results share one set of labels)
  [1]

~head on make and group: the heads of the path, outermost first, with the
params and loader results of their node, are merged below the page, its
overlay and the fallback pages

  $ gen <<'EOF'
  > Router.make ~head:Heads.site
  >   [
  >     Router.group ~path:"/t/:id<string>" ~loader:Loaders.team ~head:Heads.team
  >       [ Router.route T ~path:"/:n<int>" ~page:Pages.t ?overlay:Pages.dialog ];
  >   ]
  > EOF
  $ grep -e 'page =' -e 'overlay =' -e 'not_found =' -e 'error =' out.ml
      not_found = (fun path -> Yuka.Server.Generated.with_heads [ Heads.site () ] (Yuka.Server.Generated.default_not_found path));
      error = (fun () -> Yuka.Server.Generated.with_heads [ Heads.site () ] (Yuka.Server.Generated.default_error ()));
                       page = Yuka.Server.Generated.with_heads [ Heads.site (); Heads.team ~id ~team () ] (Pages.t ~id ~n ~team ());
                       overlay = Some (Yuka.Server.Generated.with_heads [ Heads.site (); Heads.team ~id ~team () ] (Pages.dialog ~id ~n ~team ()));

not_found under a ~head that takes a loader result

  $ gen <<'EOF'
  > Router.make
  >   [
  >     Router.group ~path:"/issue/:id<string>" ~loader:Loaders.issue ~head:Heads.issue
  >       ~not_found:Pages.missing
  >       [ Router.route Issue ~path:"/" ~page:Pages.issue ];
  >   ]
  > EOF
  File "Routes.ml", line 4, characters 17-30:
  Error: not_found here renders inside the head at line 3, which takes a loader result; declare not_found on a node above the loader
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

  $ yuka routes --shared --source Routes.ml | grep -A 6 '| \[ "item" \]'
    | [ "item" ] -> (
        match meth with
        | `GET | `HEAD -> Yuka.Router.Found (`Handler Item)
        | `PUT -> Yuka.Router.Found (`Handler Put)
        | `PATCH -> Yuka.Router.Found (`Handler Patch)
        | `DELETE -> Yuka.Router.Found (`Handler Delete)
        | _ -> Yuka.Router.Wrong_method [ `GET; `PUT; `PATCH; `DELETE ])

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
  $ grep 'cache' out.ml
    Yuka.Server.Generated.rules ~headers:[  ] ~cache:(Yuka.Server.(public ~max_age:60 ()) [@warning "-33"]) ~prerender:false ()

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
  
  let rules_0 =
  $ grep -e 'cache' -e 'not_found =' -e 'page =' -e '~headers:(' out.ml
    Yuka.Server.Generated.rules ~headers:[ security ] ~cache:(Yuka.Server.(week) [@warning "-33"]) ~prerender:false ()
      not_found = (fun path -> not_found ~path ());
                       page = about ();
      ~headers:(security)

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
  
  $ grep 'page =' out.ml
                       page = routes ();

An overlay page gets the arguments of the page; a route without one has None

  $ gen <<'EOF'
  > Router.make
  >   [
  >     Router.group ~path:"/issue/:id<string>" ~loader:Loaders.issue
  >       [ Router.route Issue ~path:"/" ~page:Pages.issue ?overlay:Pages.issue_dialog ~search:{ tab = optional string } ];
  >     Router.route Home ~path:"/" ~page:Pages.home;
  >   ]
  > EOF
  $ grep -e 'page =' -e 'overlay =' out.ml
                       page = Pages.issue ~id ~tab ~issue ();
                       overlay = Some (Pages.issue_dialog ~id ~tab ~issue ());
                       page = Pages.home ();
                       overlay = None;

  $ gen <<'EOF'
  > Router.make
  >   [
  >     Router.group ~path:"/issue/:id<string>" ~loader:Loaders.issue
  >       [ Router.route Issue ~path:"/" ~page:Pages.issue ?overlay:issue ];
  >   ]
  > EOF
  File "Routes.ml", line 4, characters 64-69:
  Error: ?overlay:issue is hidden by the param, search field or loader result issue of the route Issue; write it with its module path
  [1]

A short attachment that the generated code would hide

  $ gen <<'EOF'
  > Router.make
  >   [
  >     Router.group ~path:"/issue/:id<string>" ~loader:Loaders.issue
  >       [ Router.route Issue ~path:"/" ~page:issue ];
  >   ]
  > EOF
  File "Routes.ml", line 4, characters 43-48:
  Error: ~page:issue is hidden by the param, search field or loader result issue of the route Issue; write it with its module path
  [1]

  $ gen <<'EOF'
  > Router.make [ Router.route Issue ~path:"/issue/:id<string>" ~page:id ]
  > EOF
  File "Routes.ml", line 1, characters 66-68:
  Error: ~page:id is hidden by the param, search field or loader result id of the route Issue; write it with its module path
  [1]

  $ gen <<'EOF'
  > Router.make ~layout:children [ Router.route A ~path:"/" ~page:Pages.a ]
  > EOF
  File "Routes.ml", line 1, characters 20-28:
  Error: ~layout:children is hidden by a name of the generated server code (req, children, path, rules_N, layer_N, fallback_N); write it with its module path
  [1]

  $ gen <<'EOF'
  > Router.make [ Router.route A ~path:"/" ~page:Pages.a ~guard:rules_0 ]
  > EOF
  File "Routes.ml", line 1, characters 60-67:
  Error: ~guard:rules_0 is hidden by a name of the generated server code (req, children, path, rules_N, layer_N, fallback_N); write it with its module path
  [1]

The generated code names its request req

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
  $ grep -e 'Generated.rules' -e 'rules = ' -e '~pages' out.ml
    Yuka.Server.Generated.rules ~headers:[  ] ~prefetch:`Visible ~prerender:false ()
    Yuka.Server.Generated.rules ~headers:[  ] ~prefetch:`Off ~prerender:false ()
    Yuka.Server.Generated.rules ~headers:[  ] ~prefetch:`Hover ~prerender:false ()
    Yuka.Server.Generated.rules ~headers:[  ] ~prefetch:`Trajectory ~prerender:false ()
            rules = rules_0;
            rules = rules_1;
            rules = rules_2;
            rules = rules_3;
            rules = rules_1;
            rules = rules_1;
      ~pages:[ rules_0; rules_1; rules_2; rules_3 ]

  $ gen <<'EOF'
  > Router.make
  >   [
  >     Router.route A ~path:"/a" ~page:Pages.a;
  >     Router.route B ~path:"/b" ~page:Pages.b ~prefetch:`Off;
  >   ]
  > EOF
  $ grep -e 'Generated.rules' -e '~pages' out.ml
    Yuka.Server.Generated.rules ~headers:[  ] ~prerender:false ()
    Yuka.Server.Generated.rules ~headers:[  ] ~prefetch:`Off ~prerender:false ()
      ~pages:[ rules_0; rules_1 ]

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
  $ grep -e 'Generated.rules' out.ml
    Yuka.Server.Generated.rules ~headers:[  ] ~cache:(Yuka.Server.(public ~max_age:60 ()) [@warning "-33"]) ~prefetch:`Idle ~prerender:false ()
    Yuka.Server.Generated.rules ~headers:[  ] ~cache:(Yuka.Server.(private_cache ~max_age:5) [@warning "-33"]) ~prefetch:`Idle ~prerender:false ()
    Yuka.Server.Generated.rules ~headers:[  ] ~cache:(Yuka.Server.(none) [@warning "-33"]) ~prefetch:`Idle ~prerender:false ()

A prerendered path and a link keep the characters that a URL segment allows

  $ gen <<'EOF'
  > Router.make [ Router.route A ~path:"/@me/a&b c" ~page:Pages.a ~prerender:true ]
  > EOF
  $ grep '@me/' out.ml
      ~prerender:[ "/@me/a&b%20c" ]
  $ yuka routes --shared --source Routes.ml | grep '@me/'
      | A -> "/@me/a&b%20c"
