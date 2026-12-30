open Yuka
module T = Private.Template

let string = runtime_slot_string
let option = runtime_slot_option
let bool = runtime_slot_bool
let node = runtime_slot_node
let handler = runtime_slot_handler

let card_template =
  Private.block_template
    (T.element "div" [ T.part_attr 0 ]
       [
         T.element "a" [ T.part_attr 1; T.part_attr 2 ] [ T.part 3 ];
         T.element "input" [ T.fixed "type" "checkbox"; T.part_attr 4; T.part_attr 5; T.part_attr 6; T.part_attr 7 ] [];
       ])
    [|
      Slot_class;
      Slot_attr "title";
      Slot_url_attr ("a", "href");
      Slot_text;
      Slot_prop "value";
      Slot_bool_prop "checked";
      Slot_bool_attr "disabled";
      Slot_event "click";
    |]

let card =
  runtime_component (fun _ ->
      let view ~class_name ~title ~href ~label ~checked () =
        runtime_block card_template
          [|
            string class_name;
            option title;
            option (Some href);
            string label;
            string "v";
            bool checked;
            bool false;
            handler ignore;
          |]
      in
      fun (class_name, title, href, label, checked) -> view ~class_name ~title ~href ~label ~checked ())

let card_make ~class_name ?title ~href ~label ~checked () : client element =
  runtime_use card (class_name, title, href, label, checked)

let card_tree ~class_name ?title ~href ~label ~checked () : client element =
  element "div" [ attr "class" class_name ]
    [
      element "a" (Option.to_list (Option.map (attr "title") title) @ [ attr "href" href ]) [ text label ];
      element "input"
        ([ attr "type" "checkbox"; attr "value" "v" ] @ (if checked then [ attr "checked" "" ] else []))
        [];
    ]

let yes_template = Private.block_template (T.element "b" [] [ T.text "yes" ]) [||]

let arm on : client element = if on then runtime_block yes_template [||] else text "no"

let beside_template =
  Private.block_template (T.element "div" [] [ T.element "p" [] [ T.text "a" ]; T.part 0 ]) [| Slot_node |]

let only_template = Private.block_template (T.element "span" [] [ T.part 0 ]) [| Slot_node |]

let switch template =
  runtime_component (fun _ -> fun (on, ()) -> runtime_block template [| node (arm on) |])

let beside = switch beside_template
let only = switch only_template
let beside_make ~on () : client element = runtime_use beside (on, ())
let only_make ~on () : client element = runtime_use only (on, ())

let beside_tree ~on () : client element =
  element "div" [] [ element "p" [] [ text "a" ]; Private.element (Private.hole (fun () -> Private.node (arm on))) ]

let only_tree ~on () : client element =
  element "span" [] [ Private.element (Private.hole (fun () -> Private.node (arm on))) ]

let texts_template = Private.block_template (T.element "p" [] [ T.part 0; T.part 1 ]) [| Slot_text; Slot_text |]

let texts = runtime_component (fun _ -> fun (first, second) -> runtime_block texts_template [| string first; string second |])
let texts_make ~first ~second () : client element = runtime_use texts (first, second)
let texts_tree ~first ~second () : client element = element "p" [] [ text first; text second ]

let letter_template = Private.block_template (T.element "b" [] [ T.text "a" ]) [||]
let root_switch_template = Private.block_template (T.part 0) [| Slot_node |]

let chosen =
  runtime_component (fun _ ->
      fun ((letter : [ `A | `B ]), ()) ->
        runtime_block root_switch_template
          [| node (match letter with `A -> runtime_block letter_template [||] | `B -> text "b") |])

let fixed = runtime_component (fun _ -> fun ((), ()) -> runtime_block letter_template [||])

let section_template =
  Private.block_template (T.element "section" [] [ T.part 0; T.element "i" [] [ T.text "x" ] ]) [| Slot_instance |]

let section = runtime_component (fun _ -> fun ((child : client element), ()) -> runtime_block section_template [| node child |])
let section_make ~child () : client element = runtime_use section (child, ())
let chosen_make ~letter () : client element = runtime_use chosen (letter, ())
let fixed_make () : client element = runtime_use fixed ((), ())

let label_template = Private.block_template (T.element "p" [] [ T.part 0 ]) [| Slot_text |]

type counts = { mutable setups : int; mutable views : int }

let counted counts source =
  runtime_component (fun _ ->
      counts.setups <- counts.setups + 1;
      let first = State.get source in
      fun (label, ()) ->
        counts.views <- counts.views + 1;
        runtime_block label_template [| string (label ^ string_of_int first) |])

let theme : string Context.t = Context.make ~name:"theme" ()
let pair_template = Private.block_template (T.element "p" [] [ T.part 0; T.text " "; T.part 1 ]) [| Slot_text; Slot_text |]

let themed =
  runtime_component (fun _ ->
      let in_setup = Option.value (Context.get theme) ~default:"none" in
      fun ((), ()) ->
        let in_view = Option.value (Context.get theme) ~default:"none" in
        runtime_block pair_template [| string in_setup; string in_view |])

let themed_make () : client element = runtime_use themed ((), ())

let link_template =
  Private.block_template (T.element "a" [ T.part_attr 0 ] [ T.text "go" ]) [| Slot_url_attr ("a", "href") |]

let link = runtime_component (fun _ -> fun (href, ()) -> runtime_block link_template [| option (Some href) |])
let link_make ~href () : client element = runtime_use link (href, ())
let link_tree ~href () : client element = element "a" [ attr "href" href ] [ text "go" ]

let field_template =
  Private.block_template (T.element "input" [ T.fixed "name" "title"; T.part_attr 0 ] []) [| Slot_class |]

let field = runtime_component (fun _ -> fun (class_name, ()) -> runtime_block field_template [| string class_name |])

let in_form child : client element =
  element "form" [ attr "data-yuka-action" "save"; attr "data-yuka-key" "k" ] [ child ]

let field_make ~class_name () : client element = in_form (runtime_use field (class_name, ()))

let field_reference_template = Private.template (T.element "input" [ T.fixed "name" "title"; T.part_attr 0 ] [])

let field_reference ~class_name () : client element =
  in_form (runtime_instance field_reference_template [| runtime_attribute (attr "class" class_name) |])

let values_template =
  Private.block_template
    (T.element "div" []
       [
         T.element "select" [ T.part_attr 0 ]
           [ T.element "option" [ T.fixed "value" "a" ] [ T.text "A" ]; T.element "option" [ T.fixed "value" "b" ] [ T.text "B" ] ];
         T.element "textarea" [ T.part_attr 1 ] [];
       ])
    [| Slot_prop "value"; Slot_prop "value" |]

let values = runtime_component (fun _ -> fun (choice, note) -> runtime_block values_template [| string choice; string note |])
let values_make ~choice ~note () : client element = runtime_use values (choice, note)

let values_tree ~choice ~note () : client element =
  element "div" []
    [
      element "select" [ attr "value" choice ]
        [ element "option" [ attr "value" "a" ] [ text "A" ]; element "option" [ attr "value" "b" ] [ text "B" ] ];
      element "textarea" [ attr "value" note ] [];
    ]

let owned sizes source =
  runtime_component (fun _ ->
      let before = Private.owner_size () in
      let doubled = State.memo (fun () -> State.get source * 2) in
      sizes := (before, Private.owner_size ()) :: !sizes;
      fun ((), ()) -> runtime_block label_template [| string (string_of_int (State.get doubled)) |])

let wrapper_template = Private.block_template (T.element "span" [] [ T.part 0 ]) [| Slot_instance |]
let wrapper = runtime_component (fun _ -> fun ((child : client element), ()) -> runtime_block wrapper_template [| node child |])
let wrapper_make ~child () : client element = runtime_use wrapper (child, ())

let letter_tree letter : client element =
  element "span" []
    [ Private.element (Private.hole (fun () -> Private.node (match letter with `A -> element "b" [] [ text "a" ] | `B -> text "b"))) ]
