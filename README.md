# BlendUp

A SketchUp extension that brings Blender-style modeling interactions — Grab (G), Rotate (R), Duplicate, and quick primitive creation — into SketchUp's viewport, with a shared snapping/pivot/ghost-preview settings menu.

> **Status: in development.** This is an active personal/internal tool — hotkeys, defaults, and behavior may change without notice. Most in-app messages and tooltips are currently in Vietnamese.

## Features

- **Grab (Free Move)** — Blender-style move: drag to move, type a number to set an exact distance, lock to X/Y/Z or a custom face-normal plane, snap to geometry (closest corner / selection center / bottom center), optional align-to-face-normal rotation, and an optional "Auto Drop to Ground" raycast snap.
- **Duplicate | Grab** — Duplicates the selected Groups/Component Instances and immediately hands them to the Grab tool so you can place the copy right away. Supports array duplication (`xN` / `/N`) along the move vector.
- **Free Rotate** — Blender-style rotate: drag to rotate, type a number to set an exact angle, lock to X/Y/Z/free or a custom face-normal axis, angle snapping (90°, or 5° with Shift), and a toggle between rotating around the selection's median point or each object's individual origin.
- **Add Primitive** — Prompts for a shape (Cube / Sphere / Plane), creates it as a new group at the origin, then immediately hands it off to the Grab tool for placement.
- **Save Selection (Export)** — Saves the current selection out to a separate `.skp` file (e.g. for handing off to Blender), clearing group names in the copy first. The destination path is configured once via the menu.
- **Ghost Mode (performance)** — While dragging, hides the real geometry and previews a lightweight wireframe/bounding-box ghost instead of the full model, to keep heavy scenes responsive.

All tools share a right-click settings menu (Ghost Mode, Enable Snapping, Snap Base Point, Align to Face Normal, Pivot Point, Angle Snap, Auto Drop to Ground).

## Installation

This repo is currently developed and tested as a manually-installed SketchUp extension (no `.rbz` packaging yet):

1. Clone or download this repository.
2. Copy `BlendUp.rb` and the `BlendUp/` folder into your SketchUp `Plugins` directory:
   - macOS: `~/Library/Application Support/SketchUp <version>/SketchUp/Plugins/`
   - Windows: `%APPDATA%\SketchUp\SketchUp <version>\SketchUp\Plugins\`
3. Restart SketchUp. A **BlendUp** toolbar and an **Extensions → BlendUp** menu will appear.

## Usage

Activate a tool from the toolbar or the Extensions → BlendUp menu:

| Command | What it does |
|---|---|
| Grab \| Free Move | Move the selection, Blender-style |
| Duplicate \| Grab | Duplicate the selection, then grab the copy |
| Add Primitive | Add a Cube/Sphere/Plane, then grab it |
| Free Rotate | Rotate the selection, Blender-style |
| Save Selection | Export the selection to a `.skp` file |

Common interactions while a tool (Grab/Rotate) is active:

- **Drag** to move/rotate; **type a number + Enter** to enter an exact distance or angle.
- **Arrow keys** (or Tab/Option) to lock movement/rotation to an axis; **Down** to go back to free mode.
- **Shift** for slower/precise movement, 5° angle snapping, or (with snapping enabled during Grab) align-to-face-normal.
- **Cmd (macOS) / Alt (Windows), held** to temporarily invert the current Snap/Angle-Snap setting.
- **Ctrl** to cycle the snap base point (Grab) or toggle the pivot point between median and individual origins (Rotate).
- **Right-click** to open the shared settings menu.
- After clicking to finish a Grab, type `xN` or `/N` to array-duplicate along the move vector (Duplicate/Add Primitive flows).

Before using **Save Selection**, set a destination path once via **Extensions → BlendUp → Set Save Path**.

## Known limitations

- **Duplicate** and **Rotate** currently only support `Group` and `ComponentInstance` entities — loose geometry (faces/edges) must be grouped first.
- **Ghost Mode** defaults to on for Windows and off for macOS, working around a known crash/performance issue when raycasting against heavy geometry.

## Development

See [`DEV.md`](DEV.md) (in Vietnamese) for the local dev workflow, including how to hot-reload tool code inside SketchUp's Ruby Console without restarting the app.
