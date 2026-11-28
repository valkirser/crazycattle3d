// Crazy Cattle 3D - WebSocket relay for restrictive networks (school / work Wi-Fi).
//
// Runs on Cloudflare Workers (free plan) using one Durable Object per room.
// It only forwards messages between the HOST of a room and its CLIENTS over a normal
// HTTPS/WebSocket connection (port 443), which almost every network allows.
//
//   wss://<your-worker>/r/<ROOMCODE>?role=host
//   wss://<your-worker>/r/<ROOMCODE>?role=client&cid=<number>
//
// Text frames  = JSON control messages (the same "hello / ok / pw / deny" messages the game
//                normally sends through the public MQTT brokers).
// Binary frames = game packets.   client -> relay: payload
//                                 relay -> host  : [pid u32 BE][payload]
//                                 host -> relay  : [target u32 BE][payload]   (0 = everybody)
//                                 relay -> client: payload

const MAX_TEXT = 8192;
const MAX_BIN = 65536;
const MAX_CLIENTS = 32;

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const m = url.pathname.match(/^\/r\/([A-Z0-9]{6})$/);
    if (!m) {
      return new Response("Crazy Cattle 3D relay is running.\n", { headers: { "content-type": "text/plain" } });
    }
    if (request.headers.get("Upgrade") !== "websocket") {
      return new Response("Expected a WebSocket connection", { status: 426 });
    }
    const id = env.ROOMS.idFromName(m[1]);
    return env.ROOMS.get(id).fetch(request);
  },
};

export class Room {
  constructor(state, env) {
    this.host = null;
    this.clients = new Map(); // cid -> { ws, pid }
    this.pids = new Map();    // pid -> ws
  }

  async fetch(request) {
    const url = new URL(request.url);
    const role = url.searchParams.get("role");
    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair);
    server.accept();

    if (role === "host") {
      if (this.host) {
        server.send(JSON.stringify({ t: "error", r: "room exists" }));
        server.close(4001, "room exists");
      } else {
        this.attachHost(server);
      }
    } else if (role === "client") {
      this.attachClient(server, parseInt(url.searchParams.get("cid") || "0", 10));
    } else {
      server.close(4002, "bad role");
    }
    return new Response(null, { status: 101, webSocket: client });
  }

  attachHost(ws) {
    this.host = ws;
    ws.send(JSON.stringify({ t: "host_ok" }));
    ws.addEventListener("message", (ev) => {
      if (typeof ev.data === "string") {
        if (ev.data.length > MAX_TEXT) return;
        let m;
        try { m = JSON.parse(ev.data); } catch (e) { return; }
        if (m.cmd === "bind") {
          const c = this.clients.get(m.cid);
          if (c) { c.pid = m.pid; this.pids.set(m.pid, c.ws); }
        } else if (m.cmd === "kick") {
          const w = this.pids.get(m.pid);
          if (w) w.close(4003, "kicked");
        } else if (m.to !== undefined) {
          const c = this.clients.get(m.to);
          if (c) c.ws.send(JSON.stringify(m.msg));
        }
      } else {
        const buf = ev.data;
        if (buf.byteLength < 4 || buf.byteLength > MAX_BIN + 4) return;
        const target = new DataView(buf).getUint32(0);
        const payload = buf.slice(4);
        if (target === 0) {
          for (const w of this.pids.values()) w.send(payload);
        } else {
          const w = this.pids.get(target);
          if (w) w.send(payload);
        }
      }
    });
    const gone = () => {
      if (this.host !== ws) return;
      this.host = null;
      for (const c of this.clients.values()) { try { c.ws.close(4000, "host left"); } catch (e) {} }
      this.clients.clear();
      this.pids.clear();
    };
    ws.addEventListener("close", gone);
    ws.addEventListener("error", gone);
  }

  attachClient(ws, cid) {
    if (!this.host) {
      ws.send(JSON.stringify({ t: "nohost" }));
      ws.close(4004, "no host");
      return;
    }
    if (!cid || this.clients.size >= MAX_CLIENTS) {
      ws.close(4005, "room full");
      return;
    }
    const old = this.clients.get(cid);
    if (old) { try { old.ws.close(4006, "replaced"); } catch (e) {} }
    const entry = { ws, pid: 0 };
    this.clients.set(cid, entry);

    ws.addEventListener("message", (ev) => {
      if (!this.host) return;
      if (typeof ev.data === "string") {
        if (ev.data.length > MAX_TEXT) return;
        let msg;
        try { msg = JSON.parse(ev.data); } catch (e) { return; }
        this.host.send(JSON.stringify({ from: cid, msg }));
      } else {
        const buf = ev.data;
        if (!entry.pid || buf.byteLength > MAX_BIN) return;
        const out = new Uint8Array(4 + buf.byteLength);
        new DataView(out.buffer).setUint32(0, entry.pid);
        out.set(new Uint8Array(buf), 4);
        this.host.send(out);
      }
    });
    const gone = () => {
      if (this.clients.get(cid) !== entry) return;
      this.clients.delete(cid);
      if (entry.pid) this.pids.delete(entry.pid);
      if (this.host) { try { this.host.send(JSON.stringify({ left: entry.pid, cid })); } catch (e) {} }
    };
    ws.addEventListener("close", gone);
    ws.addEventListener("error", gone);
  }
}
