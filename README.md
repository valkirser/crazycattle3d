# CrazyCattle3D V2 test branch

[Play the V2 build](https://cattle.yuri.edu.pl/v2/) · [Play the classic version](https://cattle.yuri.edu.pl/)

The compiled browser build lives in `v2/`. Run `python3 -m http.server 8080` from the repository root and visit http://localhost:8080/v2/ to test this checkout. Launching the HTML directly from disk will block the game files.

Import `_v2/project.godot` with Godot 4.7.2 to edit the rewrite. The Web preset uses `_v2/launcher_shell.html` to send loading progress and return to the launcher. Install the matching Web template before rebuilding.

```sh
godot --headless --path _v2 --import
godot --headless --path _v2 --export-release Web
```

The root web assets and `src/` belong to the classic version. GitHub Pages serves the root of `main`. Publishing V2 requires copying only the tested `v2/` directory onto that branch. Later commits to this branch stay isolated until published.

## Original release

original game here https://4nn4t4t.itch.io/crazycattle3d !!!

## Changelog

### b1.1

- Maps load faster, and Chicago runs more smoothly during busy rounds.
- Added graphics presets.
- Chicago sheep land more close-range hits.
- The USA map saves its own progress and marks completed levels with a checkmark.
- Implemented multiplayer bleats synchronization.