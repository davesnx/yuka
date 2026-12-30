open Types

(* The kind at index [i] of a block template fixes the type of slot [i]: the
   ppx makes both from one JSX tree, and [Yuka.runtime_slot_*] makes a slot
   of that type. *)
external string : slot_value -> string = "%identity"
external option : slot_value -> string option = "%identity"
external bool : slot_value -> bool = "%identity"
external node : slot_value -> node = "%identity"

let present name = function Some value -> Attribute (Static (name, value)) | None -> No_attribute
let flag name on = if on then Attribute (Static (name, "")) else No_attribute

let part kind value =
  match kind with
  | Slot_text -> Child (Text (string value))
  | Slot_node -> Child (Hole (fun () -> node value))
  | Slot_instance -> Child (node value)
  | Slot_class -> Attribute (Static ("class", string value))
  | Slot_attr name | Slot_url_attr (_, name) -> present name (option value)
  | Slot_bool_attr name | Slot_bool_prop name -> flag name (bool value)
  | Slot_prop name -> Attribute (Static (name, string value))
  | Slot_event _ -> No_attribute

let parts (template : template) slots = Array.mapi (fun i value -> part template.kinds.(i) value) slots

let view_once component props =
  let owner = Base.new_owner () in
  Base.own (fun () -> Base.dispose_owner owner);
  Base.with_owner owner (fun () -> (Scheduler.untrack (fun () -> component.setup props)) props)

(* Props are a tuple of at least two parts: a JS array in Melange, a block of
   tag 0 on native, which reads as an array of its parts. *)
let same (old : 'p) (next : 'p) =
  let old : Obj.t array = Obj.magic old and next : Obj.t array = Obj.magic next in
  let rec from at = at < 0 || (Array.unsafe_get old at == Array.unsafe_get next at && from (at - 1)) in
  from (Array.length next - 1)

let is_child = function
  | Slot_text | Slot_node | Slot_instance -> true
  | Slot_class | Slot_attr _ | Slot_url_attr _ | Slot_bool_attr _ | Slot_prop _ | Slot_bool_prop _ | Slot_event _ ->
      false

let rec places acc = function
  | Fixed_text _ -> acc
  | Part index -> (index, true) :: acc
  | Fixed_element { attrs; children; _ } ->
      let acc =
        List.fold_left (fun acc -> function Part_attr index -> (index, false) :: acc | Fixed _ -> acc) acc attrs
      in
      List.fold_left places acc children

let template shape kinds =
  let places = places [] shape in
  let count = Array.length kinds in
  if
    not
      (List.equal Int.equal (List.sort Int.compare (List.map fst places)) (List.init count Fun.id)
      && List.for_all (fun (index, child) -> Bool.equal (is_child kinds.(index)) child) places)
  then invalid_arg "Yuka: the kinds of a block template do not match its parts";
  { (Template.of_shape shape) with kinds }
