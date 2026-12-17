"""Optional local room relay. Requires Python 3.10+ and websockets 14+."""
import asyncio
import json
import re
import struct
from urllib.parse import urlsplit, parse_qs

from websockets.asyncio.server import serve
from websockets.exceptions import ConnectionClosed

rooms = {}


class Room:
    def __init__(self, owner):
        self.owner = owner
        self.guests = {}
        self.bound = {}

    async def route(self, frame):
        if isinstance(frame, bytes):
            if len(frame) < 4:
                return
            target, = struct.unpack_from(">I", frame)
            recipients = [target] if target else list(self.bound)
            for pid in recipients:
                if pid in self.bound:
                    await deliver(self.bound[pid], frame[4:])
            return
        msg = parse(frame)
        if msg.get("cmd") == "bind":
            cid = msg.get("cid")
            if cid in self.guests and cid == msg.get("pid"):
                self.bound[cid] = self.guests[cid]
        elif msg.get("to") in self.guests:
            await deliver(self.guests[msg["to"]], json.dumps(msg.get("msg")))


def parse(text):
    if not isinstance(text, str) or len(text) > 8192:
        return {}
    try:
        value = json.loads(text)
        if isinstance(value, dict):
            return value
    except (ValueError, RecursionError):
        pass
    return {}


async def deliver(peer, payload):
    try:
        await peer.send(payload)
    except ConnectionClosed:
        pass


async def accept(peer):
    url = urlsplit(peer.request.path)
    if not re.fullmatch(r"/r/R[A-Z0-9]{5}", url.path):
        return
    args = parse_qs(url.query)
    room = rooms.get(url.path)
    if args.get("role") == ["host"]:
        if room:
            await deliver(peer, '{"t":"error","r":"Room exists"}')
            return
        room = rooms[url.path] = Room(peer)
        try:
            await deliver(peer, '{"t":"host_ok"}')
            async for frame in peer:
                await room.route(frame)
        finally:
            del rooms[url.path]
            await asyncio.gather(*(client.close() for client in room.guests.values()))
    elif args.get("role") == ["client"]:
        if not room:
            await deliver(peer, '{"t":"nohost"}')
            return
        token = args.get("cid", [""])[0]
        if not re.fullmatch("[0-9]{1,10}", token):
            return
        cid = int(token)
        if cid < 2 or cid in room.guests or len(room.guests) >= 24:
            return
        room.guests[cid] = peer
        try:
            async for frame in peer:
                msg = parse(frame)
                if msg:
                    await deliver(room.owner, json.dumps({"from": cid, "msg": msg}))
        finally:
            del room.guests[cid]
            room.bound.pop(cid, None)
            await deliver(room.owner, json.dumps({"left": cid, "cid": cid}))


async def main():
    async with serve(accept, "127.0.0.1", 8787, max_size=65536, compression=None):
        await asyncio.Future()


if __name__ == "__main__":
    asyncio.run(main())
