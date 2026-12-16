open Yuka
module Messages = I18n_shared.Messages

let check = Cases.check
let view locale () =
  element "div" []
    [ element "p" [] [ text (Messages.hello locale ~name:"island") ];
      element "span" [] [ text (I18n_shared.Format_samples.line locale) ] ]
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
  check "the island formats the numbers and the date of its locale, as the server"
    "1.234,50 | 98.765 | 22 de noviembre de 2026,1,234.50 | 98,765 | November 22, 2026" (Dom_cases.texts c "span");
  Island_cases.reset_body ()

let samples () =
  check "the same samples as on the server" (String.concat "\n" I18n_shared.Format_samples.expected)
    (String.concat "\n" (I18n_shared.Format_samples.samples ()))

let all = [ ("i18n: an island takes the locale as a prop", locale); ("i18n: locale formats", samples) ]
