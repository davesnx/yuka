type enum = { tag : string; value : string }
type kind = String | Int | Bool | Bool_text | Enum of enum list
type prop = Attribute of { name : string; kind : kind } | Event of string
type namespace = Html | Svg
type element = { namespace : namespace; props : (string * prop) list }

let snake_of_camel s =
  let b = Buffer.create (String.length s + 4) in
  String.iter
    (function
      | 'A' .. 'Z' as c ->
          Buffer.add_char b '_';
          Buffer.add_char b (Char.lowercase_ascii c)
      | c -> Buffer.add_char b c)
    s;
  Buffer.contents b

let ocaml_name name =
  let s = snake_of_camel (String.map (function '-' | '/' | ':' -> '_' | c -> c) name) in
  if Ppxlib.Keyword.is_keyword s then s ^ "_" else s

let words = String.split_on_char ' '
let attributes kind names = List.map (fun name -> (ocaml_name name, Attribute { name; kind })) (words names)
let strings = attributes String
let ints = attributes Int
let bools = attributes Bool
let bool_texts = attributes Bool_text

let enum names values =
  attributes (Enum (List.map (fun value -> { tag = ocaml_name value; value }) (words values))) names

let role =
  enum "role"
    "alert alertdialog application article banner button cell checkbox columnheader combobox complementary \
     contentinfo definition dialog directory document feed figure form grid gridcell group heading img link list \
     listbox listitem log main marquee math menu menubar menuitem menuitemcheckbox menuitemradio navigation none \
     note option presentation progressbar radio radiogroup region row rowgroup rowheader scrollbar search searchbox \
     separator slider spinbutton status switch tab table tablist tabpanel term textbox timer toolbar tooltip tree \
     treegrid treeitem"

let aria =
  bool_texts
    "aria-atomic aria-busy aria-disabled aria-expanded aria-hidden aria-modal aria-multiline aria-multiselectable \
     aria-readonly aria-required aria-selected"
  @ ints
      "aria-colcount aria-colindex aria-colspan aria-level aria-posinset aria-rowcount aria-rowindex aria-rowspan \
       aria-setsize aria-valuemax aria-valuemin aria-valuenow"
  @ enum "aria-autocomplete" "none inline list both"
  @ enum "aria-checked aria-pressed" "false mixed true"
  @ enum "aria-current" "false true page step location date time"
  @ enum "aria-haspopup" "false true menu listbox tree grid dialog"
  @ enum "aria-invalid" "false true grammar spelling"
  @ enum "aria-live" "off assertive polite"
  @ enum "aria-orientation" "horizontal vertical"
  @ enum "aria-sort" "none ascending descending other"

let events names = List.map (fun name -> ("on_" ^ name, Event name)) (words names)

let common =
  role @ aria @ ints "tabindex"
  @ strings "class id lang style"
  @ events
      "abort animationcancel animationend animationiteration animationstart auxclick beforeinput beforematch \
       beforetoggle blur cancel canplay canplaythrough change click close compositionend compositionstart \
       compositionupdate contextmenu copy cuechange cut dblclick drag dragend dragenter dragexit dragleave dragover \
       dragstart drop durationchange emptied encrypted ended error focus focusin focusout formdata fullscreenchange \
       fullscreenerror gotpointercapture input invalid keydown keypress keyup load loadeddata loadedmetadata \
       loadstart lostpointercapture mousedown mouseenter mouseleave mousemove mouseout mouseover mouseup paste pause \
       play playing pointercancel pointerdown pointerenter pointerleave pointermove pointerout pointerover pointerup \
       progress ratechange reset resize scroll scrollend securitypolicyviolation seeked seeking select \
       selectionchange selectstart slotchange stalled submit suspend timeupdate touchcancel touchend touchmove \
       touchstart transitioncancel transitionend transitionrun transitionstart volumechange waiting wheel"

let html_common =
  strings
    "about accesskey anchor autocorrect autosave color exportparts inlist is itemid itemprop itemref itemtype nonce \
     part placeholder prefix property resource security slot title typeof vocab"
  @ ints "results"
  @ bools "autofocus hidden inert itemscope"
  @ bool_texts "contenteditable draggable spellcheck"
  @ enum "autocapitalize" "off none on sentences words characters"
  @ enum "dir" "ltr rtl auto"
  @ enum "enterkeyhint" "enter done go next previous search send"
  @ enum "inputmode" "none text tel url email numeric decimal search"
  @ enum "popover" "auto manual hint"
  @ enum "translate" "yes no"
  @ enum "virtualkeyboardpolicy" "auto manual"
  @ enum "writingsuggestions" "true false"
  @ common

let svg_common =
  strings
    "accentHeight alignment-baseline alphabetic amplitude ascent attributeName attributeType azimuth baseProfile \
     baseline-shift bbox begin bias by calcMode cap-height clip clip-path color color-interpolation \
     color-interpolation-filters colorProfile crossorigin cursor cx cy d decelerate descent direction display divisor \
     dominant-baseline dur dx dy edgeMode elevation end exponent fill fill-opacity filter filterRes filterUnits \
     flood-color flood-opacity font-family font-size font-size-adjust font-stretch font-style font-variant \
     font-weight format fr from fx fy g1 g2 glyphName glyphOrientationHorizontal glyphOrientationVertical glyphRef \
     gradientTransform gradientUnits hanging height horizAdvX horizOriginX href ideographic in in2 intercept k k1 k2 \
     k3 k4 kernelMatrix kerning keyPoints keySplines keyTimes lengthAdjust letter-spacing lighting-color \
     limitingConeAngle local marker-end marker-mid marker-start markerHeight markerUnits markerWidth mask mask-type \
     maskUnits mathematical max media method min mode name numOctaves offset opacity operator order orient \
     orientation origin overflow paint-order panose1 path pathLength patternContentUnits patternUnits pointer-events \
     points pointsAtX pointsAtY pointsAtZ preserveAspectRatio r radius refX refY repeatCount repeatDur restart result \
     rotate rx ry scale seed shape-rendering slope spacing speed spreadMethod startOffset stdDeviation stemh stemv \
     stitchTiles stop-color stop-opacity strikethrough-position strikethrough-thickness stroke stroke-dasharray \
     stroke-dashoffset stroke-miterlimit stroke-opacity stroke-width surfaceScale tableValues target targetX targetY \
     text-anchor text-decoration text-rendering textLength to transform transform-origin type u1 u2 unicode \
     unicode-bidi unicodeRange unitsPerEm vAlphabetic vHanging vIdeographic values vector-effect version vertAdvY \
     vertOriginX vertOriginY viewBox viewTarget visibility width widths word-spacing writing-mode x x1 x2 \
     xChannelSelector xHeight xlink:href xlinkActuate xlinkArcrole xlinkRole xlinkShow xlinkTitle xlinkType xmlBase \
     xmlLang xmlSpace xmlns xmlnsXlink y y1 y2 yChannelSelector z zoomAndPan"
  @ ints "overline-thickness"
  @ bool_texts "autoReverse externalResourcesRequired"
  @ enum "accumulate" "none sum"
  @ enum "additive" "replace sum"
  @ enum "allowReorder" "no yes"
  @ enum "arabicForm" "initial medial terminal isolated"
  @ enum "clip-rule fill-rule" "nonzero evenodd inherit"
  @ enum "stroke-linecap" "butt round square inherit"
  @ enum "stroke-linejoin" "arcs bevel miter miter-clip round"
  @ common

let referrerpolicy =
  enum "referrerpolicy"
    "no-referrer no-referrer-when-downgrade origin origin-when-cross-origin same-origin strict-origin \
     strict-origin-when-cross-origin unsafe-url"

let blocking = enum "blocking" "render"
let fetchpriority = enum "fetchpriority" "high low auto"
let loading = enum "loading" "lazy eager"
let link_target = enum "target" "_blank _self _parent _top"
let popover_target = strings "popovertarget" @ enum "popovertargetaction" "hide show toggle"
let submit = strings "form formaction formenctype formmethod formtarget name value" @ bools "disabled formnovalidate"

let media =
  strings "crossorigin src"
  @ bools "autoplay controls loop muted playsinline"
  @ enum "preload" "none metadata auto"

let cell =
  strings "abbr headers" @ ints "colspan rowspan"
  @ enum "align" "left center right justify char"
  @ enum "scope" "row col rowgroup colgroup"

let html_elements =
  [
    ("a", strings "download href hreflang media ping rel type" @ link_target @ referrerpolicy);
    ("area", strings "alt coords download href hreflang media rel shape" @ link_target @ referrerpolicy);
    ("audio", media);
    ("base", strings "href target");
    ("blockquote q", strings "cite");
    ("button", submit @ popover_target @ enum "type" "submit reset button");
    ("canvas", strings "height width");
    ("col", strings "width" @ ints "span");
    ("colgroup", ints "span");
    ("data li", strings "value");
    ("del ins", strings "cite datetime");
    ("details", bools "open" @ events "toggle");
    ("dialog", bools "open");
    ("embed", strings "height src type width");
    ("fieldset", strings "form name" @ bools "disabled");
    ( "form",
      strings "accept-charset action autocomplete name target" @ bools "novalidate"
      @ enum "enctype" "application/x-www-form-urlencoded multipart/form-data text/plain"
      @ enum "method" "get post dialog" );
    ("html", strings "manifest version xmlns");
    ( "iframe",
      strings "allow frameborder height name sandbox scrolling src srcdoc width"
      @ ints "marginheight marginwidth" @ bools "allowfullscreen seamless" @ loading @ referrerpolicy );
    ( "img",
      strings "alt crossorigin height sizes src srcset usemap width" @ bools "ismap"
      @ enum "decoding" "async auto sync" @ loading @ referrerpolicy @ fetchpriority );
    ( "input",
      submit @ popover_target
      @ strings "accept alt autocomplete capture crossorigin dirname height list max min pattern src step width"
      @ ints "maxlength minlength size" @ bools "checked multiple readonly required"
      @ enum "type"
          "button checkbox color date datetime-local email file hidden image month number password radio range reset \
           search submit tel text time url week" );
    ("label", strings "for form");
    ( "link",
      strings "as charset crossorigin href hreflang imagesrcset integrity media rel sizes type" @ bools "disabled"
      @ fetchpriority @ blocking );
    ("map slot", strings "name");
    ("menu", strings "type");
    ("meta", strings "charset content http-equiv media name");
    ("meter", strings "form max min value" @ ints "high low optimum");
    ("object", strings "classid data form height name type usemap width wmode");
    ("ol", strings "type" @ ints "start" @ bools "reversed");
    ("optgroup", strings "label" @ bools "disabled");
    ("option", strings "label value" @ bools "disabled selected");
    ("output", strings "for form name");
    ("param", strings "name value");
    ("progress", strings "max value");
    ( "script",
      strings "charset crossorigin integrity src type" @ bools "async defer nomodule" @ referrerpolicy @ blocking
      @ fetchpriority );
    ("select", strings "autocomplete form name value" @ ints "size" @ bools "disabled multiple required");
    ("source", strings "height media sizes src srcset type width");
    ("style", strings "media type" @ bools "scoped");
    ("table", strings "cellpadding cellspacing summary width");
    ("td", cell @ strings "height width" @ enum "valign" "top middle bottom baseline");
    ( "textarea",
      strings "autocomplete dirname form name value" @ ints "cols maxlength minlength rows"
      @ bools "disabled readonly required" @ enum "wrap" "hard soft" );
    ("th", cell);
    ("time", strings "datetime");
    ( "track",
      strings "label src srclang" @ bools "default" @ enum "kind" "subtitles captions descriptions chapters metadata" );
    ("video", media @ strings "height poster width" @ bools "disablepictureinpicture");
    ( "abbr address article aside b bdi bdo body br caption cite code datalist dd dfn div dl dt em figcaption figure \
       footer h1 h2 h3 h4 h5 h6 head header hgroup hr i kbd legend main mark math menuitem nav noscript p picture pre \
       rb rp rt rtc ruby s samp search section small span strong sub summary sup tbody template tfoot thead title tr \
       u ul var wbr",
      [] );
  ]

let svg_elements =
  "animate animateMotion animateTransform circle clipPath defs desc ellipse feBlend feColorMatrix feComponentTransfer \
   feComposite feDiffuseLighting feDisplacementMap feDistantLight feDropShadow feFlood feFuncA feFuncB feFuncG \
   feFuncR feGaussianBlur feImage feMerge feMergeNode feMorphology feOffset fePointLight feSpecularLighting \
   feSpotLight feTile feTurbulence filter foreignObject g image line linearGradient marker mask metadata mpath path \
   pattern polygon polyline radialGradient rect stop switch symbol text textPath tspan use view"

let elements =
  lazy
    (let table = Hashtbl.create 256 in
     let add namespace common (tags, props) =
       List.iter (fun tag -> Hashtbl.replace table tag { namespace; props = props @ common }) (words tags)
     in
     List.iter (add Html html_common) html_elements;
     List.iter (add Svg svg_common) [ (svg_elements, []); ("feConvolveMatrix", bool_texts "preserveAlpha") ];
     add Html svg_common ("svg", []);
     table)

let find_element tag = Hashtbl.find_opt (Lazy.force elements) tag

let find_prop element label =
  match List.assoc_opt label element.props with
  | None when List.exists (fun prefix -> String.starts_with ~prefix label) [ "data"; "aria_" ] ->
      Some (Attribute { name = String.map (function '_' -> '-' | c -> c) label; kind = String })
  | found -> found

let distance s t =
  let row = Array.init (String.length t + 1) Fun.id in
  String.iteri
    (fun i c ->
      let diagonal = ref i in
      row.(0) <- i + 1;
      String.iteri
        (fun j d ->
          let cost = if c = d then !diagonal else 1 + min !diagonal (min row.(j) row.(j + 1)) in
          diagonal := row.(j + 1);
          row.(j + 1) <- cost)
        t)
    s;
  row.(String.length t)

let closest element label =
  List.map (fun (name, _) -> (distance label name, name)) element.props
  |> List.filter (fun (d, _) -> d <= 2)
  |> List.sort compare |> List.map snd |> Fun.flip List.nth_opt 0
