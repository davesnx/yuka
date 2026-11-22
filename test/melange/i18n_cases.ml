open Yuka
module Messages = I18n_shared.Messages

let check = Cases.check
let view locale () = element "p" [] [ text (Messages.hello locale ~name:"island") ]
let entry = runtime_entry ~name:"Greeting" (fun json -> Result.map view (Codec.decode Messages.locale_codec json))
let island locale = runtime_island ~name:"Greeting" ~props:(Codec.encode Messages.locale_codec locale) (view locale)

let locale () =
  let c = Island_cases.setup_page (Island_cases.page [ island Messages.Es; island Messages.base ]) in
  Dom_cases.capture_warnings ();
  Island_cases.capture_errors ();
  Island_cases.start_islands [ entry ];
  check "no hydration mismatch" "" (Dom_cases.warnings ());
  check "no error" "" (Island_cases.errors ());
  check "each island shows the messages of its locale" {js|¡Hola, island!,Hello, island!|js} (Dom_cases.texts c "p");
  Island_cases.reset_body ()

let all = [ ("i18n: an island takes the locale as a prop", locale) ]
