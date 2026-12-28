# Changelog

## 0.4.2 - 2026-12-28

- Draw recording captions and keycaps with the fonts of the recorded window, so lowercase, punctuation, Japanese, and emoji show. They were capitals or boxes.
- Fit the box of a keycap to its text, which ran over the edge.

## 0.4.1 - 2026-12-24

- Add a `focused:` criterion, `Locator#focused?`, and the `assert_focused` and `be_focused` checks.
- Find and act on Zaniah components by meaning with the `role:`, `label:`, `value:`, and `states:` criteria, and read `Locator#value` and `Locator#states`.
- Add `fill` to replace the text of an input, and the `assert_value` and `have_value` checks.
- Let clicks and other pointer actions reach components such as `UI::Button` and `UI::Checkbox`. Locators reported that they receive no events.
- Add `Locator#drag_to` and `Locator#scroll`, and accept options in `Locator#right_click`.
- Let RSpec `have_element` take `count:` and `have_tooltip` take a pattern, make negated matchers wait for the condition to end, and show a diff when a text snapshot differs.
- Generate drags, double clicks, buttons, modifiers, IME commits, and `nth` for repeated targets from recordings, and open a session in the generated test. Incomplete recorded events raise `ArgumentError`.
- Report cast dimensions in terminal cells and keep every output change after the first frame.
- Keep recorded frame delays in step with the virtual clock at frame rates that do not divide 1000 ms.
- Blend recording captions and key caps, outline highlights instead of covering the target, scale them with the recording, and keep zooms inside the window.
- Return an independent buffer from `screenshot`, so an earlier capture no longer changes with the next frame.
- Compare screenshots faster, render an unchanged frame once, and skip decoding when the PNG is identical.
- Find a nested element once when several outer matches contain it.
- Keep non-Latin test names apart in diagnostics directories and shorten names that exceed file system limits.
- Report empty screenshot regions with a clear error.

## 0.4.0 - 2026-09-24

- Support Zaniah 0.7 inspection snapshots and semantic accessibility queries.
- Use Zaniah's public font, executor, and frame APIs instead of internal instrumentation.

## 0.3.0 - 2026-09-20

- Add deterministic virtual-clock demo recording with humanized input, pixel-space chrome, and Wezen output hooks.

## 0.2.0 - 2026-09-15

- Add Minitest assertions and RSpec matchers for instrumented panels and editor decorations.
- Support Zaniah 0.2 through 0.5 in headless instrumentation.

## 0.1.0 - 2026-09-11

- Initial release.
