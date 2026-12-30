import { createSignal } from "solid-js";
import { render } from "solid-js/web";

render(() => {
  const [count, setCount] = createSignal(0);
  return <button onClick={() => setCount(count() + 1)}>{count()}</button>;
}, document.getElementById("main"));
