import { createSignal } from "solid-js";
import { hydrate } from "solid-js/web";

hydrate(() => {
  const [count, setCount] = createSignal(0);
  return <button onClick={() => setCount(count() + 1)}>{count()}</button>;
}, document.getElementById("main"));
