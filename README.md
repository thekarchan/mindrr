# Mindrr

A lightweight, keyboard-first native macOS mind mapping app.

## Features

- Keyboard-first editing: create sibling and child topics, navigate the map, and reorganize ideas with shortcuts.
- Multiple map layouts, including balanced trees, organizational charts, and fishbone diagrams.
- Customize topics with typography, colors, icons, notes, images, relationships, boundaries, and summaries.
- Organize multiple sheets in a local document; use undo, redo, and automatic recovery.
- Import Markdown and OPML outlines and supported mind-map formats; export PNG, PDF, SVG, Markdown, and OPML.
- Optional local MCP access for creating and editing saved maps.

## Build

Install Xcode and XcodeGen, then run:

```sh
./scripts/generate.sh
open Mindrr.xcodeproj
```

Build and run the Mindrr scheme. Run `./scripts/verify.sh` for the project's test and build checks.

## Local automation

Enable AI access in Settings, select a shared folder, and copy the MCP configuration to a compatible stdio client. The service can list, read, create, and append topics to saved mind maps. Access can be disabled in Settings.

## License

GNU General Public License v3.0 only. See [LICENSE](LICENSE).
