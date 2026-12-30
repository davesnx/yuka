## Learned User Preferences

- davesnx wants Mini Linear’s sidebar to stay free of issue search.

## Learned Workspace Facts

- Mini Linear scrolls `.main` independently of the sidebar. Navigation tests in `e2e/demo.ts` check scroll restoration on `.main`, not `window`.
- `Yuka.each` passes each `State.List` item to the row function as a writable `State.t`. `Yuka.each_array` handles array sources.
- `docs/` is the source for `skills/yuka/references/`. `make docs` regenerates the copy, and `make test` checks that they match.
- `make size` checks JavaScript bundle sizes against `bench/size/budget.json`.
