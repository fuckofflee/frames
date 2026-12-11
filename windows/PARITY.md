# Windows vs Mac: what differs

Compared against `mac/Sources`. Ordered by importance. `[x]` = fixed and checked in the running app, `[~]` = changed but not checked by hand, `[ ]` = open.

Original code is kept in `parity/original-src/`, screenshots in `parity/before/` and `parity/after/`.

## 1. Broken
- [x] Boards saved on the Mac open off-screen (view position is now read from the window centre, as on the Mac; checked with a test library, not a file made on a Mac)
- [~] Menu commands were unreachable: clicking the logo now opens the menu
- [~] Renaming a palette colour did nothing
- [x] Testing with `FRAMES_DATA_DIR` wrote settings and web sign-ins to the real profile
- [~] Presenting: sketch position, and Ctrl+Enter presents the storyboard
- [~] Recover adds one project back as a copy

## 2. Missing features
- [x] Storyboard: add tile, scene headings, right-click menu, Shot Details, Sketch sheet, presentation
- [~] Storyboard: blank frame, hover buttons, Replace, Alt-drop, keys, paste, Copy To / Move To, drag to reorder
- [x] Moodboard: right-click menu, drawing bar, selection handles
- [~] Moodboard: duplicate, Replace, Crop, Copy To / Move To, `[` `]`, Ctrl+1, Alt-drag pan, rotation snap, video tiles
- [x] Typography: top bar is there
- [~] Typography: each button in that bar
- [~] Palette: edit popover, drag order, add colour, colours from picture, Move to
- [x] Browse: site menu, Website/Channels switch, Pinterest and Are.na websites load
- [~] Browse: channel contents and your channel list (Are.na refused access without a token, so needs yours), add buttons, drag from a page, star a site
- [x] Pitch deck chooser and PDF export
- [x] Moodboard PNG, storyboard PDF and shot list files are written
- [~] Palette PNG, animatic video

## 3. Looks and behaviour
- [x] Floating bars, sidebar, section tabs, accent selection style (dark and light)
- [x] Settings window, project colour popover, search window
- [x] Dot grid, palette boxes, headers and "Add category"
- [~] Details & Tags, Colour Palette, Crop, Templates, Automatic Backups, Installed Fonts dialogs
- [~] Default accent follows Windows; theme also applies to websites and dialogs
- [~] Close x only on hover; empty-board hints; dragging the browse panel wider

## Later requests
- [x] Colour picker looks like the Mac Colours window (wheel and sliders; no palettes, picture or pencil tabs)
- [x] Websites show no scroll bar when idle; a thin one appears while scrolling (it cannot be dragged)
- [x] Rounded window corners on Windows 10 (slightly jagged, no window shadow; maximise and other screen scaling not checked)
- [x] "Add a website…" in the site menu (adding pictures from such a site not tried)
- [~] "Add a website…" on the Mac (remove with a right-click): not built or run yet; the GitHub build compiles it
- [x] Details & Tags blanked the whole app; fixed
- [x] Language setting: English, French, Spanish, German, Italian (French and German looked at; the others not)
- [~] Language setting on the Mac: written without a Swift compiler, never built or run
- [~] Section names, shot presets, CSV headings and the text inside exports stay in English

## Mac features brought over (December 2026)
Checked in the running app under Linux (Xvfb, hidden window) with the test harness; not yet on a Windows PC.
- [x] Mind map sections: branches, Tab / Enter, fold buttons, + handle (click or drag to a spot), drag an idea onto another to hang it, Ctrl+A then Ctrl+G frames a named group
- [~] Mind map: landing outlines, lift and glide animations, arrows walking the map, auto spacing toggle, fold all, PNG export of branches and frames, pictures dropped on an idea
- [x] Notes: Notes area, sidebar row, Markdown styling while typing (headings, lists, bold, highlight, tags), Link button and Ctrl+K menu
- [~] Notes: "/" block menu, drag a board item onto selected words or drop it with a ghost, links followed from a note, Ctrl+Alt+N, Ctrl+Shift+N
- [x] Areas: layout preset tabs (Board, Research, Writing), +, area type menu, split, maximize, close; Research is an area now
- [~] Ctrl+1 to Ctrl+9 switch presets (Ctrl+1 no longer fits a moodboard; the zoom-to-fit button does)
- [x] Keep Frames above other apps: pin in the top-left bar, opacity slider beside it (the slider never pins and never drags the window)
- [~] Video tiles: speed (1×, 2×, 0.5×), loop, mute and scrubber on hover
- [~] YouTube: "Add this video" and "Still frame" on a YouTube page in Research; the board plays the video in YouTube's embedded player (could not be tried here: YouTube is blocked in the test machine)
- [x] Selected and active controls filled with the accent colour, black or white text

- [x] Black theme in Settings (dark on pure black); the dark theme now fills selected rows with the accent too, it showed none
- [x] Browse tabs: + opens a site in a new tab, the site menu changes the current one, x or middle-click or right-click closes (checked under Linux; websites themselves blocked in the test machine)

## Windows first, then the Mac (December 2026)
Checked in the running app under Linux with the test harness. Brought to the Mac on 10 December (⌘ in place of Ctrl, ⌘-click in place of Ctrl-click, ⌘/ for the shortcuts).
- [x] Ctrl+C, Ctrl+X, Ctrl+V copy board elements between any boards (frames become pictures and back, as with Copy To)
- [x] Right-click a picture: Copy Image, Save a Copy…, Open Source Page
- [x] Storyboard: Duplicate (Ctrl+D or right-click)
- [x] Research: open the page shown in your own browser
- [x] Keyboard Shortcuts sheet: Help menu (Ctrl+/) and Settings
- [x] Shift+1 shows the whole moodboard, Shift+2 zooms to the selection
- [x] Storyboard: Ctrl-click and Shift-click pick several frames, to delete, copy, Copy To or Move To together
- [x] Notes: Save as Markdown… in a note's right-click menu
- [x] Palette: right-click a category for Copy All Colours and Copy as CSS
- [x] Right-click an empty spot on a moodboard: add pictures or text there, Select All, Show Everything, Actual Size

## Not possible on Windows
- AirDrop (Back Up makes the same file to send another way)
