<p align="center">
  <img src="docs/icon.png" width="128" alt="Paint icon">
</p>

<h1 align="center">Paint</h1>

<p align="center">
  A simple raster image editor for macOS in the spirit of classic Paint, built with SwiftUI + AppKit.
</p>

<p align="center">
  <img alt="Platform" src="https://img.shields.io/badge/platform-macOS-lightgrey">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-5-orange">
  <img alt="UI" src="https://img.shields.io/badge/UI-SwiftUI-blue">
  <img alt="License" src="https://img.shields.io/badge/license-MIT-green">
</p>

<p align="center">
  <b>English</b> · <a href="README.md">Русский</a>
</p>

> The app's interface is in Russian.

## Features

**Tools**
- Pencil, eraser, fill bucket, color picker, magnifier
- Text directly on the canvas
- 9 brush types: regular, two calligraphy brushes, airbrush, oil, crayon, marker, natural pencil, watercolor
- 18 shapes: line, curve, oval, rectangles, polygon, triangles, diamond, pentagon, hexagon, arrows, stars
- Rectangular and free-form (lasso) selection

**Image**
- Crop to selection, resize and skew
- Rotate 90° / 180°, flip vertically and horizontally
- Invert colors, color editor, palette
- Image properties (canvas size)

**Files**
- Open and save PNG, JPEG, BMP, GIF, TIFF
- Paste from clipboard or from a file
- Print, set image as desktop background
- Undo / redo

**Interface**
- Tool panel, tool settings inspector, status bar
- Rulers and gridlines, zoom

## Keyboard shortcuts

| Action | Shortcut |
|---|---|
| New / Open / Save | ⌘N / ⌘O / ⌘S |
| Undo / Redo | ⌘Z / ⇧⌘Z |
| Select all / Deselect | ⌘A / ⌘D |
| Invert selection | ⇧⌘I |
| Crop | ⇧⌘K |
| Resize and skew | ⌘W |
| Rotate right / left | ⇧⌘R / ⇧⌘L |
| Invert colors | ⌃⌘I |
| Edit colors | ⇧⌘C |
| Image properties | ⌘E |
| Zoom in / out / 100% | ⌘= / ⌘- / ⌘0 |
| Rulers / Gridlines / Inspector | ⌘R / ⌘G / ⌥⌘I |
| Print | ⌘P |

## Building

Requirements: macOS and an Xcode version that supports the SDK set in the project.

```bash
git clone https://github.com/aiwebkz/Paint.git
cd Paint
open Paint.xcodeproj
```

Then pick the **Paint** scheme in Xcode and press **⌘R**.

Or from the terminal:

```bash
xcodebuild -project Paint.xcodeproj -scheme Paint -configuration Release build
```

## Project structure

```
Paint/
├── PaintApp.swift       # entry point, menus and shortcuts
├── ContentView.swift    # main window
├── CanvasView.swift     # canvas: drawing, selection, text
├── PaintDocument.swift  # document state, files, undo/redo
├── Bitmap.swift         # pixel operations and transforms
├── Tools.swift          # tools, brushes, shapes
├── Panels.swift         # tool panel, inspector, status bar
├── ColorPalette.swift   # color palette
└── Dialogs.swift        # resize and properties dialogs
```

## License

[MIT](LICENSE)
