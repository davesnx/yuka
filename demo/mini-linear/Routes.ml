open Demo_shared

let routes =
  Router.make ~not_found:Pages.not_found ~error:Pages.error
    ~headers:[ ("x-content-type-options", "nosniff") ]
    ~cache:no_store
    [
      Router.route About ~path:"/about" ~page:Pages.about ~prerender:true;
      Router.route Before_hydration ~path:"/before-hydration" ~page:Pages.before_hydration;
      Router.route Pending_parts ~path:"/pending" ~page:Pages.pending;
      Router.route Attach ~path:"/attach" ~page:Pages.attach ~search:{ got = optional string };
      Router.group ~path:"/" ~layout:Pages.shell ~head:Pages.site_head ~not_found:Pages.not_found
        ~error:Pages.error
        [
          Router.route Issues ~path:"/" ~page:Pages.index ~search:{ q = optional string; label = many string };
          Router.route My_issues ~path:"/my" ~page:Pages.my_issues ~search:{ q = optional string; label = many string };
          Router.route Insights ~path:"/insights" ~page:Pages.insights;
          Router.route Report ~path:"/report" ~page:Pages.report;
          Router.route Settings ~path:"/settings" ~page:Pages.settings ?overlay:Pages.settings_dialog;
          Router.route Canvas ~path:"/canvas" ~page:Pages.canvas;
          Router.route Create ~path:"/new" ~page:Pages.create;
          Router.group ~path:"/issue/:id<string>" ~loader:Loaders.issue
            ~not_found:Pages.issue_not_found
            [ Router.route Issue ~path:"/" ~page:Pages.issue ~search:{ comments = optional string; delay = optional int } ];
        ];
      Router.group ~path:"/w/:workspace<Model.Workspace.t>" ~layout:Pages.Workspace.shell
        [
          Router.route Workspace_issues ~path:"/" ~page:Pages.Workspace.index
            ~search:{ q = optional string; label = many string };
          Router.route Workspace_my_issues ~path:"/my" ~page:Pages.Workspace.my_issues
            ~search:{ q = optional string; label = many string };
          Router.route Workspace_insights ~path:"/insights" ~page:Pages.Workspace.insights;
          Router.route Workspace_report ~path:"/report" ~page:Pages.Workspace.report;
          Router.route Workspace_settings ~path:"/settings" ~page:Pages.Workspace.settings
            ?overlay:Pages.Workspace.settings_dialog;
          Router.route Workspace_canvas ~path:"/canvas" ~page:Pages.Workspace.canvas;
          Router.route Workspace_create ~path:"/new" ~page:Pages.Workspace.create;
          Router.group ~path:"/issue/:id<string>" ~loader:Loaders.Workspace.issue
            ~not_found:Pages.Workspace.issue_not_found
            [ Router.route Workspace_issue ~path:"/" ~page:Pages.Workspace.issue ~search:{ comments = optional string; delay = optional int } ];
        ];
      Router.get Issues_json ~path:"/issues.json"
        ~handler:Handlers.issues_json
        ~cache:(public ~max_age:60 ());
      Router.redirect ~path:"/issues" ~to_:(Permanent "/");
    ]
