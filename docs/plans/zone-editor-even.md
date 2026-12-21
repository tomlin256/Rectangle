# Zone editor: select zones and make their widths or heights even

Closes [tomlin256/Rectangle#8](https://github.com/tomlin256/Rectangle/issues/8).

Status: approved 2026-12-21; implemented and installed 2026-12-21; the check by hand is left for Rob. Nothing touches `snap-modes` or an upstream file: every edit is in
`Rectangle/SnapModes/Zones/` and `RectangleTests/`.

## Goal

In the zone editor, Option-click selects zones, and a right-click menu offers "Make Widths Even" and "Make
Heights Even" for them. With nothing selected the menu acts on every zone of that display.

## Design

- **What "even" means.** Take the distinct left and right edges of the chosen zones, `p0 < p1 < … < pn`. Keep
  `p0` and `pn`; put each one between at `p0 + (pn - p0) * i / n`, as `ZoneLayout.columns` rounds. Three columns
  come out a third each. Heights are the same on the other axis.
- **What moves.** Each divider at an inner `pi` that has a chosen zone on it moves whole, so a zone that is not
  chosen but shares that divider moves with it; the layout must still tile. A divider at the same position that
  touches no chosen zone stays.
- **When it is refused.** `ZoneLayout.evening(zonesAt:axis:) -> ZoneLayout?` is a pure function beside `moving`,
  `splitting` and `merging`. It returns nil when there are fewer than two intervals, when nothing would change,
  or when the result fails `validate()` (a zone under `minimumSide`, or an edge pushed past a divider that stays).
  A nil result disables the menu item, so no edit can leave an invalid layout.
- **Selection.** `ZoneEditorModel.selection: Set<Int>` of zone indexes, toggled by Option-click (plain click still
  splits, Shift-click still splits across). It is emptied when the number of zones changes (split, combine, undo
  or reset of one), since indexes then name other zones. Selected zones draw with a stronger fill and border.
- **Menu.** Right-click or Control-click anywhere in the view: "Make Widths Even", "Make Heights Even", a
  separator, "Clear Selection" (disabled when empty). Each even item is one `change(to:)`, so one Undo step.
  A second hint line reads "Option-click to select zones. Right-click to make widths or heights even."
- A zone that spans two intervals (an L of chosen zones) gets even grid lines, not equal zones; that is the rule
  above applied as written, and the plan states it rather than refusing it.

## Steps

Each step ends with the gate in `CLAUDE.md` passing, a checkpoint commit and a push.

1. **Plan doc.** Commit this file; put its path in the issue. Done: pushed.
2. **`evening` on `ZoneLayout`** (`ZoneLayoutEditing.swift`). Tests in `SnapZoneTests.swift`: three uneven columns
   become thirds; rows likewise; a chosen subset (three rows in the right half) leaves the left half alone; an
   unchosen zone on a moved divider moves with it; two dividers at one position, only the one touching a chosen
   zone moves; already even, one zone, and a bad index give nil; a result under `minimumSide` gives nil; every
   non-nil result passes `validate()`.
3. **Selection and the edit in `ZoneEditorModel`.** `toggleSelection(at:)`, `clearSelection()`,
   `canMakeEven(_:)`, `makeEven(_:)`. Tests in `SnapZoneEditorTests.swift`: toggle on and off; a point on a
   divider or outside selects nothing; empty selection evens every zone; one Undo restores; selection empties on
   split, combine and an undo that changes the count, and survives a divider drag; `onChange` fires on a
   selection change so the view redraws.
4. **View: Option-click, menu, drawing, hint** (`ZoneEditorWindow.swift`). `menu(for:)` builds the menu;
   `mouseDown` with Control shows it, with Option toggles. Tests extend `testEditorViewTurnsEventsIntoEdits`: an
   Option-click event selects and does not split; `menu(for:)` has the three items with the right enabled
   states; performing an item's action changes the model's layout.
5. **Docs and close.** Declaration comments carry the rules; `own_build.py install`, a check by hand on the
   Mac (select, even, undo, Done, reopen), the plan's Outcome, a closing comment, close the issue by hand.

## Self-review

- Assumption: Option is free in the editor (Command turns snapping off, Shift splits across). Checked in
  `ZoneEditorView`: no handler reads Option.
- Assumption: AppKit does not show a view's menu on Control-click once `mouseDown` is overridden without `super`,
  so step 4 handles Control itself. If it does show it, the handler is dropped, not doubled.
- Risk: a right-click menu on a borderless window above the preview level may open behind it. Step 4's hand
  check covers it; the fix is `NSMenu.popUpContextMenu(_:with:for:)` from the view, which follows the window.
- Risk: "even" surprises on an L-shaped selection. The menu item stays enabled and Undo is one step; a stricter
  rule (refuse unless each chosen zone spans one interval) is a one-line guard if you prefer it.
- Not in scope: a keyboard shortcut for the two commands, rubber-band selection, "even both ways" as one item.

## Outcome

Steps 1 to 4 are done as planned, each with the gate passing (983 tests at the last), and the build is installed.

- `ZoneLayout.evening(zonesAt:axis:)`, with 6 tests in `ZoneLayoutEditingTests`, one of them a walk of 400 random
  splits, combines and evenings.
- `ZoneEditorModel`: `selection`, `toggleSelection(at:)`, `clearSelection()`, `zonesToEven`, `canMakeEven(_:)`,
  `makeEven(_:)`, with 3 tests in `ZoneEditorModelTests`. None of them acts while a divider is held.
- `ZoneEditorView`: `menu(for:)`, Option-click, Control-click through `showMenu`, the stronger drawing of a
  selected zone and the second hint line, tested in `testEditorViewTurnsEventsIntoEdits`.

Deviations:

- The hint is a second line under the first, since one line with both would be wider than a small display.
- The menu's titles are the same with and without a selection.

Left for Rob, by hand on the installed build, before the issue is closed:

- Option-click two or three zones, right-click, "Make Widths Even": the edges move, one Undo puts them back, Done
  saves and the layout is there when the editor opens again.
- The menu opens above the editor's window, not behind it.
- Control-click opens the menu once, and the zone under it is not split.
