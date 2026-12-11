# Frames file format

The Mac and Windows apps read and write the same files.

- `library.json` in the data folder: `{ version: 1, projects, selectedProjectID?, info?, templates? }`
- `Assets/` next to it holds every picture, video, audio and font file by name.
- `info` maps a file name to `{ source?, author?, title?, tags?, video? }`. `video` is an online video (a YouTube address) that the stored picture, its thumbnail, stands in for: the Mac app plays it in place on boards.
- `.framesproject` is a zip with `project.json` (`{ version: 1, project, info }`) and `Assets/<file>`.

Swift's `Codable` shapes are kept as they are: an enum case is `{ "case": { "_0": value } }`, a rectangle is `[[x, y], [w, h]]`, a point or size is `[a, b]`, absent optionals are left out, and identifiers are upper-case UUIDs.
The Windows tests (`windows/tests`) load a library written by the Mac app and check it round-trips unchanged.
