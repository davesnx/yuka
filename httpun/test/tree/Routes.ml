Router.make ~layout:App.root ~not_found:App.not_found
  ~headers:[ ("x-site", "test") ]
  [
    Router.route Home ~path:"/" ~page:App.home ~prerender:true;
    Router.route Docs ~path:"/docs" ~page:App.docs ~prerender:true
      ~headers:[ ("x-twice", "a"); ("x-twice", "b") ];
    Router.group ~path:"/post/:slug<string>" ~loader:App.post ~prerender:true
      [ Router.route Post ~path:"/" ~page:App.post_page ];
    Router.route Secret ~path:"/secret" ~page:App.secret;
    Router.route Warned ~path:"/warned" ~page:App.warned;
    Router.route Slow ~path:"/slow" ~page:App.slow;
    Router.route Stuck ~path:"/stuck" ~page:App.stuck;
    Router.route Gated ~path:"/gated" ~page:App.gated;
    Router.route Page ~path:"/:parts<string...>" ~page:App.page ~prerender:true;
    Router.endpoint Feed ~path:"/feed.xml" ~method_:`GET ~handler:App.feed
      ~prerender:true;
    Router.endpoint Patched ~path:"/patched" ~method_:`PATCH ~handler:App.patched;
    Router.endpoint Ticks ~path:"/ticks" ~method_:`GET ~handler:App.ticks;
    Router.endpoint Flood ~path:"/flood" ~method_:`GET ~handler:App.flood;
    Router.endpoint Framing ~path:"/framing" ~method_:`GET ~handler:App.framing;
  ]
