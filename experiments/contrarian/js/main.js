let current = null;
let owner = [];

const signal = (v) => ({ v, obs: new Set() });

const get = (s) => {
  if (current) {
    s.obs.add(current);
    current.deps.push(s.obs);
  }
  return s.v;
};

const cleanup = (c) => {
  for (const o of c.deps) o.delete(c);
  c.deps = [];
};

const run = (c) => {
  cleanup(c);
  const prev = current;
  current = c;
  c.fn();
  current = prev;
};

const set = (s, v) => {
  s.v = v;
  for (const c of [...s.obs]) run(c);
};

const watch = (fn) => {
  const c = { fn, deps: [] };
  owner.push(c);
  run(c);
};

const root = (f) => {
  const prev = owner;
  const o = (owner = []);
  const n = f();
  owner = prev;
  return [n, o];
};

const template = (html) => {
  const t = document.createElement("template");
  t.innerHTML = html;
  return t.content.firstChild;
};

const keyed = (parent, items, key, render) => {
  let cache = new Map();
  watch(() => {
    const fresh = new Map();
    const nodes = [];
    for (const item of items()) {
      const k = key(item);
      let e = cache.get(k);
      if (e) cache.delete(k);
      else e = root(() => render(item));
      fresh.set(k, e);
      nodes.push(e[0]);
    }
    for (const [n, o] of cache.values()) {
      n.remove();
      o.forEach(cleanup);
    }
    cache = fresh;
    let after = null;
    for (let i = nodes.length - 1; i >= 0; i--) {
      const n = nodes[i];
      if (n.nextSibling !== after || n.parentNode !== parent) parent.insertBefore(n, after);
      after = n;
    }
  });
};

const adjectives = ["pretty", "large", "big", "small", "tall", "short", "long", "handsome", "plain", "quaint", "clean", "elegant", "easy", "angry", "crazy", "helpful", "mushy", "odd", "unsightly", "adorable", "important", "inexpensive", "cheap", "expensive", "fancy"]; // prettier-ignore
const colors = ["red", "yellow", "blue", "green", "pink", "brown", "purple", "brown", "white", "black", "orange"]; // prettier-ignore
const nouns = ["table", "chair", "house", "bbq", "desk", "car", "pony", "cookie", "sandwich", "burger", "pizza", "mouse", "keyboard"]; // prettier-ignore

const pick = (a) => a[Math.floor(Math.random() * a.length)];

let nextId = 1;
const build = (n) => {
  const a = [];
  for (let i = 0; i < n; i++)
    a.push({ id: nextId++, label: signal(`${pick(adjectives)} ${pick(colors)} ${pick(nouns)}`) });
  return a;
};

const shell = template(
  `<div class="container"><div class="jumbotron"><div class="row"><div class="col-md-6"><h1>OCaml</h1></div><div class="col-md-6"><div class="row"><div class="col-sm-6 smallpad"><button id="run" class="btn btn-primary btn-block" type="button">Create 1,000 rows</button></div><div class="col-sm-6 smallpad"><button id="runlots" class="btn btn-primary btn-block" type="button">Create 10,000 rows</button></div><div class="col-sm-6 smallpad"><button id="add" class="btn btn-primary btn-block" type="button">Append 1,000 rows</button></div><div class="col-sm-6 smallpad"><button id="update" class="btn btn-primary btn-block" type="button">Update every 10th row</button></div><div class="col-sm-6 smallpad"><button id="clear" class="btn btn-primary btn-block" type="button">Clear</button></div><div class="col-sm-6 smallpad"><button id="swaprows" class="btn btn-primary btn-block" type="button">Swap Rows</button></div></div></div></div></div><table class="table table-hover table-striped test-data"><tbody></tbody></table><span class="preloadicon glyphicon glyphicon-remove" aria-hidden="true"></span></div>`,
);
const rowTemplate = template(
  `<tr><td class="col-md-1"></td><td class="col-md-4"><a></a></td><td class="col-md-1"><a><span class="glyphicon glyphicon-remove" aria-hidden="true"></span></a></td><td class="col-md-6"></td></tr>`,
);

const rows = signal([]);
const selected = signal(0);
const main = document.getElementById("main");
main.append(shell.cloneNode(true));
const on = (id, f) => (document.getElementById(id).onclick = f);
on("run", () => set(rows, build(1000)));
on("runlots", () => set(rows, build(10000)));
on("add", () => set(rows, rows.v.concat(build(1000))));
on("update", () => {
  for (let i = 0; i < rows.v.length; i += 10) {
    const r = rows.v[i];
    set(r.label, r.label.v + " !!!");
  }
});
on("clear", () => set(rows, []));
on("swaprows", () => {
  const a = rows.v.slice();
  if (a.length > 998) {
    [a[1], a[998]] = [a[998], a[1]];
    set(rows, a);
  }
});

keyed(
  main.firstChild.firstChild.nextSibling.firstChild,
  () => get(rows),
  (r) => r.id,
  (r) => {
    const tr = rowTemplate.cloneNode(true);
    const td1 = tr.firstChild;
    const td2 = td1.nextSibling;
    const a1 = td2.firstChild;
    td1.textContent = r.id;
    watch(() => (a1.textContent = get(r.label)));
    watch(() => (tr.className = get(selected) === r.id ? "danger" : ""));
    a1.onclick = () => set(selected, r.id);
    td2.nextSibling.firstChild.onclick = () => set(rows, rows.v.filter((x) => x !== r));
    return tr;
  },
);
