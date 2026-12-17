# CrazyCattle3D • Godot rewrite

Extract the entire folder, import project.godot in Godot 4.7.2, let the models and sound files import, then press F5. The ZIP contains editable source. Web and Windows export presets are included. Install matching Godot templates to export.

The supplied models, art, sound, typography, map placements, original 640 × 480 viewport and wheel-based handling are retained. The Compatibility renderer, 4∶3 letterboxing, lighting and new steering logic can change the look and feel slightly. Original assets and credits belong to their respective creators.

## Play

- Drive with W and S, steer with A and D. Space bleats and activates the Chicago action.
- Press Escape to pause, restart or leave. Multiplayer continues while the menu is open.
- In solo play, Space retries after elimination or continues after victory. Hold the right mouse button to look around as a spectator. Use WASD, Q/E and Shift to fly.
- Complete Ireland, Egypt and Sweden to collect trophies. Chicago has independent completion progress.
- Use the gear on the main menu for quality, sound, display and cheats. When enabled, Insert opens the solo cheat menu. Multiplayer requires cheats off.
- The first launch reads compatible values from the original savefile.tres, usa_progress.cfg and perf.cfg. New settings and progress use user://herd.cfg. Reset affects the new profile only.

## Multiplayer

Every player needs this rewrite. The host chooses standard or battle royale, map, teams, room size and bot count. Share the R-prefixed room code with players. After elimination, switch between surviving players with A/D, the arrow keys or mouse buttons.

The new protocol uses the relay URL supplied with the project. Its availability is outside the game’s control. This build uses WebSocket rooms exclusively. The previous MQTT/WebRTC fallback, native plugins and network diagnostic screen were removed. The host simulates collisions and eliminations, clients send controls and interpolate snapshots. High latency can delay steering. Passwords are optional room locks, not account security. Use a unique game-only password.

For a local test with two instances on one computer, install Python 3.10+ and websockets 14 or newer. Run `python relay/server.py` from the project directory. Put `ws://127.0.0.1:8787` in relay_url.txt in Godot’s user data directory (Project → Open User Data Folder). Remove that file to restore the default. The bundled test relay listens only on localhost.

## Project guide

- **profile.gd** handles settings, legacy progress and threaded map loading. **screen.gd** connects the original menu and pause scenes.
- **arena.gd** manages the match, scoring, camera changes and player input. **racer.gd** caches actor components. **flock.gd** groups nearby sheep into 22-unit cells and updates steering in rotating groups.
- **scenery.gd** batches grass by region. High and Normal keep all 473 tufts. Low draws half and Potato omits them. Lower presets also reduce 3D resolution, label range and AI update frequency.
- **room.gd**, **mp_menu.gd** and **mp_lobby.gd** handle online play. **freecam.gd** and **cheat_menu.gd** own their respective controls.
- The four map files store editable spawn transforms on the arena root. The original 539 spawn markers and five steering ShapeCasts per bot were removed. Sweden now instantiates 250 rollover casts including the player, down from 1,495 total ShapeCast nodes. These counts describe the scene structure and do not measure FPS.
