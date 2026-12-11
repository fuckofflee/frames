# Frames

A minimal macOS workspace for storyboards and moodboards. SwiftUI, macOS 14 or later, no third-party dependencies.

## Run

```bash
./scripts/install.sh && open /Applications/Frames.app
```

This installs Frames in the Applications folder. `./scripts/build_app.sh` only builds `build/Frames.app`.

Tests: `swift test`. To work in Xcode, open `Package.swift`.

## Using it

**Sidebar:** Search at the top, then your projects with **New Project** under them. The open project lists its sections
below it: click to open, drag to reorder, hover for a close button, double-click to rename. Right-click a project to give
it a colour, rename, save as a template, send or delete. Settings is the gear at the bottom left. The window has no title bar: drag the strips at the top to move it, and hide or show the sidebar with the button beside the logo (⌃⌘S).

**Sections:** a new project starts with one moodboard. `+` adds a moodboard, colour palette, typography board or
storyboard. Tabs above the board (switch them off in Settings) can be renamed, dragged to reorder, and closed on hover.

| Storyboard | |
|---|---|
| Drop images or videos | Inserted where you drop them |
| Option-drop on a frame | Replaces that frame's image |
| Drag a frame | Reorder |
| Right-click | Replace, fill/show whole image, remove |
| Bottom-right bar | Add, aspect ratio, frame size, show/hide descriptions |

| Moodboard | |
|---|---|
| Drop or paste images or videos | Placed freely |
| Drag / corner handles | Move / resize, proportions locked |
| Double-click empty space | New text |
| Double-click image | Add a note |
| Scroll, pinch, ⌘-scroll | Pan and zoom (Option-drag also pans) |
| `]` `[`, ⌘D, arrows | Front, back, duplicate, nudge (Shift for 10) |
| ⌘0, ⌘1 | Actual size, fit everything |

**Browse panel:** the button at the top right (or ⇧⌘A) opens a panel with Are.na and Pinterest. Drag its left edge to
resize, or expand it; its tabs and buttons are in the toolbar. **Pinterest** is the website itself: sign in on the page, then drag pins onto a board, or open a pin
and use the button below it. Frames tries for the largest copy and records the pin link. Video pins come in as stills.

**Are.na:** **Website** shows are.na itself: drag images or
block links onto a board, or open a block and use the button under the page. Signing in there is separate
from the token. **Channels** is a simpler list: paste a public channel link, or add a personal
access token in Settings to list your own channels. Drag a block onto a board, or hover and press `+` (text
blocks go on moodboards only). Files are copied into your library. Frames only reads from Are.na.

Videos (MOV, MP4, M4V) show a poster frame; press play to loop them in place, hover to pause or mute.

⌘Z / ⇧⌘Z undo and redo, until you quit. ⌘, opens theme (system, light, dark) and accent colour settings.

## Features

| | How |
|---|---|
| Export | ⌘E or the share button: storyboard as PDF, moodboard as PNG |
| Present and animatic | Space or ⌘↩. Arrows step, Space plays, Esc closes. Add a soundtrack with the music button |
| Shot details | Camera button on a frame: size, lens, movement, seconds on screen (default 3) |
| Colour palette section | Boxes grouped in categories you name (accents, undertones, anything). Eyedropper, "colours of a picture", or drop a picture on a category. Drag colours between categories |
| Typography section | Add a folder of fonts, font files or installed fonts to see them with sample text. "Lines" keeps them one per line |
| Background picture | Settings › Background picture: shown behind the sidebar and around the workspace |
| Sources and tags | Right-click › Details & Tags. Web and Are.na imports record their source |
| Send between boards | Right-click › Copy To or Move To (any project). Storyboards take images and videos only |
| Moodboard tools | Snapping guides (hold Control to disable), Arrange menu, Tidy Up, ⌘G / ⇧⌘G, rotate handle, Crop |
| Search | ⌘F, across all projects |
| Backup and sharing | File › Back Up Project, or Send Project with AirDrop. Double-clicking a `.framesproject` file adds it as a new project |
| Automatic backups | One dated copy per day (14 kept). File › Recover from Automatic Backups |
| Blank frames and sketching | Blank-frame button, or the pencil on any frame: pen, pencil, marker, crayon, line, arrow, eraser |
| Sketching on moodboards | Scribble button. Esc finishes. Select text or a sketch to change its colour |
| Scenes | Right-click a frame › Start a Scene Here |
| Video, shot list, pitch deck | Export button: MP4 animatic with soundtrack, CSV, or a combined PDF |
| Templates | New Project menu in the sidebar. Right-click a project › Save as Template, or build one in Manage Templates |

## Architecture

```
Sources/FramesCore   no UI: data model, persistence, undo, image decoding, layout maths
Sources/Frames
  App/               entry point, menus, settings, appearance
  Sidebar/           projects
  Workspace/         section tabs; maps a section type to its view
  Storyboard/        structured grid
  Moodboard/         freeform canvas
  Arena/             Are.na sign-in, channel list, import
  Browse/            the side panel and its websites
  Shared/            image loading, import, input events
  Features/          presentation, sheets, search, file actions
```

### Data model

```
Library → Project → BoardSection → SectionContent
                                     .storyboard(Storyboard)  ordered frames, one aspect ratio
                                     .moodboard(Moodboard)    items with free rects, stacking order, viewport
```

The two workspaces are different types: a storyboard frame has no position or size, only an order.
A new section type is a new `SectionContent` case plus its view, wired up in `WorkspaceView`.

### Storage

`~/Library/Application Support/Frames/` holds `library.json` and `Assets/` (untouched copies of imported images and videos).
Unused assets are removed at the next launch. An unreadable library is backed up, never overwritten silently.
Set `FRAMES_DATA_DIR` to use another folder.

## Icon and logo

The app icon's design lives in `Resources/logo.json`. After changing it, run `swift scripts/make_icon.swift` and then
`./scripts/install.sh`. Regenerating needs the SF Pro Display font installed on the Mac; the shipped result
(`Resources/AppIcon.icns`, `Resources/logo.png`) is ordinary artwork and needs no font. The logo above the sidebar search
is drawn from `Resources/logo-mark.svg`, in the accent colour (regenerate `Shared/LogoMark.swift` when it changes).

## Not included yet

Quick capture, shared or live-synced projects, sound from video clips in exported animatics, and virtualising very long storyboards (several hundred frames).
