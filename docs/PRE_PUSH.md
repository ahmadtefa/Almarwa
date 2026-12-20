# What a push has to pass

`.githooks/pre-push` runs two gates. Each one exists because the thing it checks
reached a build before it was a gate.

Enable it once per clone:

    git config core.hooksPath .githooks

## 1. English text in the UI

The same gate as in KAYAN runs here when `tool/english_ui` is present, and is
skipped with a line saying so when it is not.



## 2. desloppify's mechanical score

`desloppify scan` runs, and its `objective_score` must not fall below the number
in `tool/quality-floor.txt` (Almarwa Lite: 80.6). The floor is a floor, not a target: it
moves up when the score does, and a commit that lowers it says why in its message.

The scan's findings are reviewed, not obeyed. On 20 December 2026 the security
dimension reported 7 findings here; all of them were the licence-state domain
suffix, the ESM `new Function('m', 'return import(m)')` trick in a CJS entry
point, and `innerHTML` writes whose values are escaped. None was a leak. A
finding is a question, and the answer is written down before anything is changed.

## What is not here

The scan takes about fifteen seconds, so it runs on every push. Anything slower
(Flutter analyze, the test suites, the desktop builds) stays in CI, where it can
run on a machine that has the SDK and the time.
