# Crazy Cattle 3D – Multiplayer

## How it works (nothing to host)

| Part | What is used | Cost |
|---|---|---|
| Finding each other (signaling) | free public **MQTT brokers** over secure WebSocket (EMQX, HiveMQ, Mosquitto, Eclipse) | free |
| Game traffic | **WebRTC** peer-to-peer (the host is player 1, everyone else connects to the host) | free |
| NAT traversal | free public **STUN** servers (Google, Cloudflare) | free |
| Hosting the web build | itch.io, GitHub Pages, Cloudflare Pages or Netlify (static files only) | free |

No server of yours is ever involved. The first letter of a room code tells joiners which
broker the host is on, so the code alone is enough to join.

## Setup (already done in this project)

* `Net` is registered as an autoload in `project.godot` (`net.gd`).
* **Desktop / editor** needs the WebRTC extension: it is bundled in `addons/webrtc/`
  (Windows x64, Linux x64, macOS). Reopen the project once so Godot registers it.
  **Browser builds need nothing** – WebRTC is built into the web export.
* Web export: `export_presets.cfg` contains a "Web" preset (threads OFF, so no special
  server headers are required). Install the export templates, then
  Project → Export → Web → Export Project, and upload the files in `build/web/`
  (zip them for itch.io, set "This file will be played in the browser").

## Menus / rules

* Main menu → **Multiplayer** → create a room or join with a 6-character code.
* **Settings → Cheats** (saved in the save file, default OFF). While cheats are ON the
  Multiplayer button shows an error and the cheat menu (INS) only works when the option is ON.
  Cheats are never available inside a multiplayer room.
* Host controls in the lobby: game mode (Standard / Battle Royale), map, teams
  (Player vs Player / Players vs Bots), number of bots, max players (2–12, can be changed any time
  in the lobby, never below the current player count).
* **Player vs Player** – last player alive wins, no bots. Battle Royale guns can hit other players.
* **Players vs Bots** – all players are one team; guns pass through teammates, so teammates can
  only be eliminated by making them fall over / hit the fence. Players win when all bots are dead,
  bots win when all players are dead.
* Dead players spectate (free camera). After the result everybody returns to the lobby.

## Newer features

* **Room passwords** – set one when creating a room (optional field) or change/remove it in the lobby
  ("Set"). Joining a locked room opens `mp_password.tscn`. The password is never sent: the joiner
  answers a random challenge with a SHA-256 hash, so it can't be read from the public broker
  (a weak password could still be guessed offline).
* **Unique names** – a second "Bob" becomes "Bob (1)", then "Bob (2)"...
* **Spectating** – when you die you watch the other alive players; **A / D** (or ← / →, or left / right
  mouse button) switch player. If nobody is left you get the normal free camera.
* **Messages** – countdown / "you won" / "X WINS!" use playernode's own `RichTextLabel5` (green) and
  `RichTextLabel2` (red) under `VehicleBody3D/detect_dead`. The top-left label `RichTextLabel` now
  shows your name instead of the game title.
* **Player list** in the multiplayer HUD (`%PlayerList` in `mp_hud.tscn`): alive = green, dead = grey/struck.
* **Player-vs-player ramming** – other players are ghosts on physics layer 2 (they do not collide
  physically; Godot's kinematic bodies tunnel through the heavy sheep). When a ghost touches one of
  *your* sheep, `mp_match.gd` applies a ram impulse from the closing speed: side hits (T-bone) from about
  8 m/s flip a sheep, head-on hits mostly push. Tune the `RAM_*` constants at the top of `mp_match.gd`.

## Scenes you can edit freely

All scenes find their nodes by **unique name** (`%Name`). Move, restyle or delete nodes as you
like – every node is optional. Keep the names to keep the features.

| Scene | Script | Names the script looks for |
|---|---|---|
| `mp_menu.tscn` | `mp_menu.gd` | `NameEdit` `CreatePassword` `CreateRoom` `JoinCode` `JoinRoom` `Back` `Status` |
| `mp_lobby.tscn` | `mp_lobby.gd` | `RoomCode` `LockState` `CopyCode` `Password` `PasswordLabel` `PasswordRow` `SetPassword` `Mode` `MapSel` `Teams` `Bots` `BotsHint` `MaxPlayers` `PlayerList` `PlayersTitle` `Start` `Leave` `Status` |
| `mp_hud.tscn` | `mp_match.gd` | `Status` `Code` `PlayerList` `Spectate` |
| `mp_password.tscn` | `mp_password.gd` | `Title` `Text` `Password` `Error` `Ok` `Cancel` |
| `mp_message.tscn` | `mp_message.gd` | `Title` `Text` `Ok` (popup; also used for the "cheats enabled" error) |
| `remote_player.tscn` | `remote_player.gd` | `sheep` `sheep/gun` `NameLabel` (Impact font) `CollisionShape3D` `Explode` `explosion` (keep collision layer 2 / mask 0) |
| `mp_theme.tres` | – | shared look of all multiplayer scenes |

## Settings in `net.gd`

* `BROKERS` – the public MQTT brokers (tried in order, first letter of the room code = index).
* `STUN_URLS` / `TURN_SERVERS` – if some players can't connect (strict firewalls / mobile
  networks), add a TURN server there (free tiers exist, e.g. metered.ca "Open Relay").
* `MAPS` – maps shown per mode. To add a map: put it in `MAPS`; the level needs a player start and
  AI sheep instances (their positions become spawn points; `max_bots` = number of AI sheep).

## Honest limits

* Tested here with real Godot 4.7.2 processes (host + 1–2 clients, WebRTC, a local MQTT broker):
  room create/join, full-room refusal, lobby sync, PvB and PvP rounds on Ireland and Chicago,
  bot replication, hits, leave/host-left handling and cheat gating all passed.
  **Not tested** (no internet / browser in my sandbox): the real public brokers and an actual browser build.
* Public brokers are shared and free: if one is down the host automatically tries the next.
  Room codes are random but not a security feature.
* Players are client-authoritative (each player simulates their own sheep), so a modified client can cheat.
* WebRTC without TURN connects roughly 85–90 % of the time; see TURN above.


## Exporting: Web + Windows (crossplay)

Both exports use the same multiplayer code and the same free infrastructure (public MQTT brokers
for finding the room, WebRTC for the game), so **browser players and Windows players can join the
same rooms**. The only rule: everybody must run the same version. If not, the joiner gets a clear
"Game version mismatch" message (see `NET_VERSION` in `net.gd` - bump it when you change the
network code; for web players: reload the page with Ctrl+F5 because of the browser cache).

### Before you export - project files that must exist

Godot ignores folders that start with a dot, so assets inside `.assets/` are **not exported**.
These files must live in the project root / their own folder (not in `.assets/`):

* `sheep.glb`, `fencircular.glb`, `pyramid.glb`, `rock.glb`, `stonehouse.glb`, `amazingfence.glb`
  (without them the levels have no sheep/player - that was the "level has no player start" error)
* `numbers/numbersheet.png` (the digit font used for the sheep numbers)

### Option A - in the editor

1. Editor -> Manage Export Templates -> download the templates for your Godot version.
2. Project -> Export. Two presets exist: **Web** and **Windows Desktop**.
3. Export Project (untick "Export With Debug" for release builds).
   * Windows: ship the **whole folder** `build/windows/` (`CrazyCattle3D.exe`, `.pck` and the
     `libwebrtc_native...dll`). Zip it. Windows may show a SmartScreen warning because the exe is not signed.
   * Web: upload the content of `build/web/` to itch.io (zip, "play in browser") or any static host
     over HTTPS. Threads are off, so no special headers are needed.

### Option B - one command (`tools/export_all.bat` or `tools/export_all.sh`)

Runs the import + both exports from the command line.

### Option C - GitHub Actions (nothing to install)

Push the project to GitHub. `.github/workflows/export.yml` builds Web + Windows on every push and
attaches `CrazyCattle3D-web.zip` / `CrazyCattle3D-windows.zip` as artifacts. Pushing a tag such as `v1.0`
also creates a Release with both zips. "Run workflow" with *deploy_pages* ticked publishes the web
build on GitHub Pages (free) - enable Pages -> Source: GitHub Actions in the repo settings first.

### Notes

* `build/` contains a `.gdignore` so Godot does not import the exported files back into the project.
* The Windows preset does not edit the exe icon/version (that needs the `rcedit` tool); turn on
  `Application -> Modify Resources` in the preset if you have it set up.
* Windows players hosting a room may get a Windows Firewall prompt once; allow it.


## School / work networks (firewalls)

**Why it fails there.** Direct play needs three things a school network usually blocks:
1. the public MQTT servers used to find rooms (unusual ports such as 8084 / 8884 / 8081),
2. UDP to the internet (WebRTC and STUN) - and even inside the school, Wi-Fi "client isolation"
   stops devices from talking to each other directly,
3. on desktop builds: TLS inspection (the school proxy re-signs HTTPS certificates).

**What the game does about it now**
* **Network test** button (top-left of the multiplayer menu): checks every public server, the relay,
  and UDP, and tells you what to do. Run this first on the school network.
* All public servers are tried **at the same time**, so a blocked network fails in a few seconds.
* Desktop builds retry once with certificate checks off when normal TLS fails (school proxy).
* **Relay mode**: everything goes through ONE `wss://` connection on port 443 to a small relay server
  that you deploy once (free). Room codes starting with **R** are relay rooms.
  * **Auto** (default): direct if it works, otherwise relay. If the host's network blocks UDP/STUN the
    room is created on the relay automatically. If the relay is not configured, only direct rooms exist.
  * Optional dropdown: add an `OptionButton` named `ConnectionMode` to `mp_menu.tscn` (Auto / Direct / Relay;
    filled by the script) and an optional `Label` named `Transport` to `mp_lobby.tscn`.
* Web and Windows players can mix in the same relay room (it is just WebSocket).

**Setting up your own Cloudflare Workers relay**

1. In the `relay` folder, copy `wrangler.example.toml` to `wrangler.toml`.
2. Run `npx wrangler login` and `npx wrangler deploy` from that folder.
3. For local testing, put the relay address in `user://relay_url.txt`. Use **Project → Open User Data Folder** in Godot to find it.

Distributed builds that use a relay need a public hostname.

Other free hosts work too: `relay/server.js` is the same relay for plain Node.js (`npm i ws && node server.js`).
Free-plan note (estimate): Cloudflare's free tier allows 100k requests/day and counts 20 WebSocket messages
as one request, which should be hours of small matches per day; heavy use may need the paid plan.

**Honest limits**
* I tested the relay (Node version and the real Worker code in Cloudflare's local runtime) with host +
  1-2 clients, passwords, matches and Auto fallback. I could **not** test a real school network, the real
  Cloudflare deployment or a browser, and some networks cannot be beaten: allow-list-only filters,
  or a filter that blocks `workers.dev`. If `workers.dev` is blocked use a custom domain on the Worker
  or host `server.js` elsewhere - the Network test shows which one is reachable.
* The game page itself must load: itch.io is often blocked in schools; GitHub Pages or Cloudflare Pages
  are more often allowed.
* Desktop builds ignore the system proxy (Godot has no proxy support). On proxy-only networks use the
  **web build**: the browser tunnels WebSocket through the proxy automatically.
* If nothing works, a phone hotspot or home network always does.


## Performance & loading (what changed and what you can still do)

**Measured on a slow single-core test VM** (CPU only, headless). Time per physics tick; 60 fps needs under 16.7 ms.

| Level (sheep) | Before | After |
|---|---|---|
| Sweden (249), first seconds | 20.2 ms | 9.3 ms |
| Sweden, later in the match | 8.6 ms | 3.9 ms |
| Egypt (136) | 11.7 ms | 6.5 ms |
| Chicago (100) | 9.4 ms | 6.0 ms |
| Ireland (54) | 4.1 ms | 3.5 ms |

The number of sheep that survive the first seconds stayed the same in my tests.

* **`perf.gd` (autoload `Perf`)**
  * Each sheep has 6 `ShapeCast3D` nodes that were re-run every tick (Sweden: 1,500 per tick, the biggest cost).
    The AI only reads the results, so they are now refreshed in round-robin slices within a budget
    (`CAST_BUDGET`). With under ~50 sheep every cast is still refreshed every tick (identical to before).
    Raise `CAST_BUDGET` for exact old behaviour, lower it for more speed.
  * Dead sheep used to keep their body + 4 wheels simulating forever; they are now removed 5 s after exploding.
  * Sheep numbers (`Label3D`) are not drawn beyond 70 m.
  * **Graphics quality, key F10**: your levels turn on SDFGI and SSAO, which are very expensive in the
    desktop (Forward+) renderer. Medium (default) turns SDFGI off, Low also turns SSAO and glow off, High is the
    original look. This is the part I could not measure (no GPU here). Change `DEFAULT_QUALITY` in `perf.gd`.
    The web build uses the Compatibility renderer, which ignores these effects anyway.
* **Multiplayer loading**
  * Single-player and multiplayer use the same level scenes. Edit the `Marker3D` nodes under `SheepSpawns`
    in the level scene to move sheep start positions for both modes. The level's `sheep_scene` property
    supplies the sheep for single-player and multiplayer bots.
  * Single-player spawns one sheep at every marker. Multiplayer starts with an empty level, uses the same
    markers for player and bot positions, and spawns bots only when the lobby is set to Players vs Bots.
  * While you are in the lobby the selected map is loaded in the background; "Start" then only has to switch scenes.
  * A loading screen (`mp_loading.tscn`, nodes `Text` / `Bar`) shows progress and "Waiting for the other players...".
* **Download size**: the five long music tracks are now Ogg Vorbis (`*.ogg`; the `.wav` originals stay in the project
  but are excluded from exports). The web `index.pck` went from 34.5 MB to 26.9 MB.

**Further ideas (not done)**
* Web: the engine `index.wasm` is ~39 MB. Host it where it is Brotli/gzip-compressed (Cloudflare Pages, GitHub Pages) - it
  shrinks to roughly a quarter. A custom engine build without unused modules can cut it further (advanced).
* ~470 `Sprite3D` scenery nodes in Ireland are one draw call each; merging them into a `MultiMeshInstance3D` helps weak GPUs.
* Large textures (pyramid, pistol...) can be downscaled; check Debugger -> Monitors and the Visual Profiler on your machine.
* `display/window/vsync/vsync_mode=0` (VSync off) makes GPUs run flat out; set it to 1 if cards get hot.
