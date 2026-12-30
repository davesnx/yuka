open Yuka
open Block_cases

let html element = Private.to_html (Private.node element)

let in_island element =
  let session = Private.session ~streaming:false ~islands_only:true in
  Private.print session (fun () ->
      Private.node (runtime_island ~name:"Block" ~props:`Null (fun () -> element)))

let on_page element =
  let session = Private.session ~streaming:false ~islands_only:true in
  Private.print session (fun () -> Private.node element)

let island_html inner =
  {|<yuka-island data-name="Block" data-id="i1" style="display:contents">|} ^ inner
  ^ {|</yuka-island><script type="application/json" data-yuka-props="i1">null</script>|}

let check = Alcotest.(check string)

let attributes () =
  check "text, class, attribute and URL attribute slots"
    (html (card_tree ~class_name:"card" ~title:"T" ~href:"/x?a=1&b=2" ~label:"Hi <you>" ~checked:true ()))
    (html (card_make ~class_name:"card" ~title:"T" ~href:"/x?a=1&b=2" ~label:"Hi <you>" ~checked:true ()));
  check "absent attribute, unchecked"
    (html (card_tree ~class_name:"" ~href:"/" ~label:"" ~checked:false ()))
    (html (card_make ~class_name:"" ~href:"/" ~label:"" ~checked:false ()));
  check "expected HTML"
    {|<div class="card"><a title="T" href="/x">Hi</a><input type="checkbox" value="v" checked=""></div>|}
    (html (card_make ~class_name:"card" ~title:"T" ~href:"/x" ~label:"Hi" ~checked:true ()))

let node_slot () =
  List.iter
    (fun on ->
      let arm = if on then "then" else "else" in
      check (arm ^ ": beside a sibling, as a hole") (html (beside_tree ~on ())) (html (beside_make ~on ()));
      check (arm ^ ": only child, as a hole") (html (only_tree ~on ())) (html (only_make ~on ()));
      check (arm ^ ": beside a sibling, in an island")
        (in_island (beside_tree ~on ()))
        (in_island (beside_make ~on ()));
      check (arm ^ ": only child, in an island") (in_island (only_tree ~on ())) (in_island (only_make ~on ()));
      check (arm ^ ": outside an island") (on_page (beside_tree ~on ())) (on_page (beside_make ~on ())))
    [ true; false ];
  check "markers beside a sibling" "<div><p>a</p><!--[--><b>yes</b><!--]--></div>" (html (beside_make ~on:true ()));
  check "no markers as the only child" "<span>no</span>" (html (only_make ~on:false ()));
  check "in an island" (island_html "<div><p>a</p><!--[-->no<!--]--></div>") (in_island (beside_make ~on:false ()));
  check "no markers outside an island" "<div><p>a</p><b>yes</b></div>" (on_page (beside_make ~on:true ()))

let text_slots () =
  check "two texts" "<p>a<!---->b</p>" (html (texts_make ~first:"a" ~second:"b" ()));
  check "two texts, as elements" (html (texts_tree ~first:"a" ~second:"b" ())) (html (texts_make ~first:"a" ~second:"b" ()));
  check "an empty text prints nothing" "<p>b</p>" (html (texts_make ~first:"" ~second:"b" ()));
  check "two empty texts" "<p></p>" (html (texts_make ~first:"" ~second:"" ()));
  check "no separator outside an island" "<p>ab</p>" (on_page (texts_make ~first:"a" ~second:"b" ()))

let instances () =
  check "a match root has range markers" "<section><!--[--><b>a</b><!--]--><i>x</i></section>"
    (html (section_make ~child:(chosen_make ~letter:`A ()) ()));
  check "the other arm" "<section><!--[-->b<!--]--><i>x</i></section>"
    (html (section_make ~child:(chosen_make ~letter:`B ()) ()));
  check "a fixed root has none" "<section><b>a</b><i>x</i></section>" (html (section_make ~child:(fixed_make ()) ()));
  List.iter
    (fun letter ->
      check "an only child: a match root as a hole" (html (letter_tree letter))
        (html (wrapper_make ~child:(chosen_make ~letter ()) ())))
    [ `A; `B ];
  check "an only child has no markers" "<span><b>a</b></span>" (html (wrapper_make ~child:(chosen_make ~letter:`A ()) ()));
  check "an only child with a fixed root" "<span><b>a</b></span>" (html (wrapper_make ~child:(fixed_make ()) ()))

let setup_and_view () =
  ignore (html empty);
  let source = State.make 1 in
  let counts = { setups = 0; views = 0 } in
  let component = counted counts source in
  let printed = ref [] and runs = ref 0 and control = ref 0 in
  let (), stop =
    with_owner (fun () ->
        Effect.before (fun () ->
            incr runs;
            printed := html (runtime_use component ("n", ())) :: !printed);
        Effect.before (fun () ->
            incr control;
            ignore (State.get source)))
  in
  Alcotest.(check (list string)) "printed once" [ "<p>n1</p>" ] !printed;
  Alcotest.(check int) "setup runs one time" 1 counts.setups;
  Alcotest.(check int) "view runs one time" 1 counts.views;
  State.set source 2;
  Alcotest.(check int) "a tracked read runs its effect again" 2 !control;
  Alcotest.(check int) "the read in setup is not tracked" 1 !runs;
  stop ()

let instance_owner () =
  ignore (html empty);
  let source = State.make 2 and sizes = ref [] in
  let component = owned sizes source in
  check "printed" "<p>4</p><p>4</p>" (html (fragment [ runtime_use component ((), ()); runtime_use component ((), ()) ]));
  Alcotest.(check (list (pair int int))) "each setup runs in a new owner, which owns its memo" [ (0, 1); (0, 1) ] !sizes;
  Alcotest.(check bool) "the owner is disposed with the render" false (Private.has_readers source)

let context () =
  check "setup and view see the provided value" "<!--[--><p>dark<!----> <!---->dark</p><!--]-->"
    (html (Context.provide theme "dark" (fun () -> themed_make ())));
  check "none above" "<p>none<!----> <!---->none</p>" (html (themed_make ()))

let url_check () =
  let href = "javascript:alert(1)" in
  check "as an attribute" (html (link_tree ~href ())) (html (link_make ~href ()));
  check "blocked" {|<a href="about:blank#blocked">go</a>|} (html (link_make ~href ()));
  check "kept" {|<a href="/a">go</a>|} (html (link_make ~href:"/a" ()))

let form_errors () =
  let print element =
    let session = Private.session ~streaming:false ~islands_only:false in
    Private.set_form session ("save", "k", [], [ (Some "title", "Missing") ]);
    Private.print session (fun () -> Private.node element)
  in
  let block = print (field_make ~class_name:"c" ()) in
  check "as a template" (print (field_reference ~class_name:"c" ())) block;
  check "aria-invalid"
    {|<form data-yuka-action="save" data-yuka-key="k"><input name="title" class="c" aria-invalid="true" aria-describedby="save-k-title-error" autofocus=""></form>|}
    block

let value_props () =
  check "select and textarea value" (html (values_tree ~choice:"b" ~note:"\nx" ())) (html (values_make ~choice:"b" ~note:"\nx" ()));
  check "expected HTML"
    {|<div><select><option value="a">A</option><option value="b" selected="">B</option></select><textarea>n</textarea></div>|}
    (html (values_make ~choice:"b" ~note:"n" ()))

let same_props () =
  let label = "a" and items = [| 1 |] in
  Alcotest.(check bool) "same parts" true (Private.same_props (label, items) (label, items));
  Alcotest.(check bool) "a part not ==" false (Private.same_props (label, items) (label, [| 1 |]));
  Alcotest.(check bool) "first part" false (Private.same_props (label, items) ("b", items))

let kinds_checked () =
  let module T = Private.Template in
  let refused name shape kinds =
    Alcotest.check_raises name (Invalid_argument "Yuka: the kinds of a block template do not match its parts") (fun () ->
        ignore (Private.block_template shape kinds))
  in
  refused "a missing kind" (T.element "p" [] [ T.part 0 ]) [||];
  refused "an extra kind" (T.element "p" [] [ T.part 0 ]) [| Slot_text; Slot_text |];
  refused "an attribute kind on a child" (T.element "p" [] [ T.part 0 ]) [| Slot_class |];
  refused "a child kind on an attribute" (T.element "p" [ T.part_attr 0 ] []) [| Slot_node |];
  refused "a repeated part" (T.element "p" [ T.part_attr 0 ] [ T.part 0 ]) [| Slot_class; Slot_text |]

let () =
  Alcotest.run "blocks"
    [
      ( "print",
        [
          Alcotest.test_case "attribute slots" `Quick attributes;
          Alcotest.test_case "node slot" `Quick node_slot;
          Alcotest.test_case "text slots" `Quick text_slots;
          Alcotest.test_case "instance roots" `Quick instances;
          Alcotest.test_case "setup and view" `Quick setup_and_view;
          Alcotest.test_case "instance owner" `Quick instance_owner;
          Alcotest.test_case "context" `Quick context;
          Alcotest.test_case "url check" `Quick url_check;
          Alcotest.test_case "form errors" `Quick form_errors;
          Alcotest.test_case "value props" `Quick value_props;
          Alcotest.test_case "same props" `Quick same_props;
          Alcotest.test_case "kinds checked" `Quick kinds_checked;
        ] );
    ]
