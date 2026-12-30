import * as Yuka from "yuka/yuka.js";
import * as Caml_option from "melange.js/caml_option.js";
const registry = Yuka.Client.registry({ hd: Yuka.Client.lazy_entry("Demo_shared.Counter", () => Yuka.Client.promise_map((m) => m.register, import("../../../_build_contra/default/demo/client/out/demo/shared/counter.js"))), tl: 0 }, 0);
Yuka.render(Caml_option.some(registry), undefined, undefined, false, undefined, undefined, undefined);
