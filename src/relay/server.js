// Same relay as worker.js, as a plain Node.js server (any free host that runs Node,
// or your own PC for testing):   npm i ws && node server.js        (PORT env var, default 8787)
// Put it behind HTTPS (wss://) for the web build - hosts like Render / Fly.io / Koyeb do that for you.
const { WebSocketServer } = require("ws");

const MAX_TEXT = 8192, MAX_BIN = 65536, MAX_CLIENTS = 32;
const rooms = new Map(); // code -> { host, clients: Map(cid -> {ws, pid}), pids: Map(pid -> ws) }

const wss = new WebSocketServer({ port: parseInt(process.env.PORT || "8787", 10) });

wss.on("connection", (ws, req) => {
  const url = new URL(req.url, "http://x");
  const m = url.pathname.match(/^\/r\/([A-Z0-9]{6})$/);
  if (!m) return ws.close(4002, "bad path");
  const code = m[1];
  const role = url.searchParams.get("role");
  let room = rooms.get(code);

  if (role === "host") {
    if (room && room.host) { ws.send(JSON.stringify({ t: "error", r: "room exists" })); return ws.close(4001, "room exists"); }
    room = { host: ws, clients: new Map(), pids: new Map() };
    rooms.set(code, room);
    ws.send(JSON.stringify({ t: "host_ok" }));
    ws.on("message", (data, isBinary) => {
      if (!isBinary) {
        const s = data.toString();
        if (s.length > MAX_TEXT) return;
        let msg; try { msg = JSON.parse(s); } catch (e) { return; }
        if (msg.cmd === "bind") { const c = room.clients.get(msg.cid); if (c) { c.pid = msg.pid; room.pids.set(msg.pid, c.ws); } }
        else if (msg.cmd === "kick") { const w = room.pids.get(msg.pid); if (w) w.close(4003, "kicked"); }
        else if (msg.to !== undefined) { const c = room.clients.get(msg.to); if (c) c.ws.send(JSON.stringify(msg.msg)); }
      } else {
        if (data.length < 4 || data.length > MAX_BIN + 4) return;
        const target = data.readUInt32BE(0);
        const payload = data.subarray(4);
        if (target === 0) { for (const w of room.pids.values()) w.send(payload, { binary: true }); }
        else { const w = room.pids.get(target); if (w) w.send(payload, { binary: true }); }
      }
    });
    ws.on("close", () => {
      if (rooms.get(code) !== room) return;
      rooms.delete(code);
      for (const c of room.clients.values()) c.ws.close(4000, "host left");
    });
  } else if (role === "client") {
    if (!room || !room.host) { ws.send(JSON.stringify({ t: "nohost" })); return ws.close(4004, "no host"); }
    const cid = parseInt(url.searchParams.get("cid") || "0", 10);
    if (!cid || room.clients.size >= MAX_CLIENTS) return ws.close(4005, "room full");
    const old = room.clients.get(cid); if (old) old.ws.close(4006, "replaced");
    const entry = { ws, pid: 0 };
    room.clients.set(cid, entry);
    ws.on("message", (data, isBinary) => {
      if (!room.host) return;
      if (!isBinary) {
        const s = data.toString();
        if (s.length > MAX_TEXT) return;
        let msg; try { msg = JSON.parse(s); } catch (e) { return; }
        room.host.send(JSON.stringify({ from: cid, msg }));
      } else {
        if (!entry.pid || data.length > MAX_BIN) return;
        const out = Buffer.alloc(4 + data.length);
        out.writeUInt32BE(entry.pid, 0); data.copy(out, 4);
        room.host.send(out, { binary: true });
      }
    });
    ws.on("close", () => {
      if (room.clients.get(cid) !== entry) return;
      room.clients.delete(cid);
      if (entry.pid) room.pids.delete(entry.pid);
      if (room.host && room.host.readyState === 1) room.host.send(JSON.stringify({ left: entry.pid, cid }));
    });
  } else {
    ws.close(4002, "bad role");
  }
});
console.log("Crazy Cattle relay listening on port " + (process.env.PORT || 8787));
