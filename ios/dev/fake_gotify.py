"""A pretend Gotify for trying the app in the simulator, with made-up messages. Needs aiohttp.

    python ios/dev/fake_gotify.py        # then, with the app installed in a booted simulator:
    SIMCTL_CHILD_GOTIFY_DEMO_URL=http://localhost:8099 xcrun simctl launch booted <your APP_ID>

POST /say?title=..&message=..&priority=.. sends a live one.
"""
import struct
import zlib
from datetime import datetime, timedelta, timezone

from aiohttp import web

APPS = [  # id, name, icon colour (None for an app that never uploaded one)
    (1, "Backups", (40, 120, 200)), (2, "Home Assistant", (24, 160, 222)), (3, "Container updates", None),
    (4, "Grafana", (232, 110, 40)), (5, "Printers", (60, 150, 90)), (6, "Proxmox", (200, 80, 40)),
    (7, "Uptime Kuma", (80, 180, 120)), (8, "UniFi", (30, 90, 220)), (9, "Plex", (210, 160, 20)),
    (10, "Seafile", (150, 90, 180)),
]
LINK = {"client::notification": {"click": {"url": "https://example.org/laundry"}}}
MARKDOWN = {"client::display": {"contentType": "text/markdown"}}
SAMPLES = [  # app, title, message, priority, extras
    (2, "Washing done", "Laundry's ready. Line or dryer, your call. 🧺", 5, LINK),
    (1, "Backup finished", "## Laptop to NAS\n- **Files:** 1,204 new\n- **Took:** 6 min\n\nSee the [log](https://example.org/log).",
     4, MARKDOWN),
    (3, "Update available", "caddy 2.11.3 to 2.11.4 on the Docker VM", 2, {}),
    (4, "Disk space low", "nas /mnt/media is 92% full", 8, {}),
    (5, "Print finished", "Gopher keyring, 1 h 12 min", 5, {}),
    (2, "Garage door open", "Open for 15 minutes", 5, {}),
    (7, "Down: Audiobookshelf", "Timeout after 48 s. Retrying.", 8, {}),
    (6, "Snapshot complete", "All 9 guests, 4 min", 2, {}),
    (2, "Water meter", "Yesterday: 612 litres", 2, {}),
    (8, "New device on Wi-Fi", "Espressif joined the IoT network with the address 192.0.2.57", 4, {}),
    (1, "", "A message with no title, and enough words that it has to run on to several lines so the list shows where it "
     "cuts off. Kererū, kākā and tūī all came to the feeder this morning, which has nothing to do with backups.", 4, {}),
    (9, "Recently added", "Taskmaster, series 22, episode 6", 2, {}),
    (10, "Sync error", "Documents library: 1 file could not be uploaded", 5, {}),
    (3, "wud", "New version of immich: 2.9.1\nhttps://example.org/releases/immich", 2, {}),
    (5, "Filament running low", "PLA Basic black, about 80 g left", 5, {}),
    (2, "💧 Water leak", "The laundry leak sensor (behind the washer) is wet.", 9, {}),
]
now = datetime.now(timezone(timedelta(hours=13)))
messages = []
for i in range(130):
    app, title, text, priority, extras = SAMPLES[i % len(SAMPLES)]
    messages.append({"id": 130 - i, "appid": app, "title": title, "message": text, "priority": priority, "extras": extras,
                     "date": (now - timedelta(minutes=7 * i * (1 + i / 6))).isoformat().replace("+13:00", "789+13:00")})
sockets = set()


def png(colour, shape):
    def white(x, y):
        dx, dy = x - 31.5, y - 31.5
        return [dx * dx + dy * dy < 320, max(abs(dx), abs(dy)) < 16, abs(dx) + abs(dy) < 22, abs(dy) < 6 or abs(dx) < 6,
                abs(dy) < 16 and abs(dx) < (dy + 17) / 1.7, 130 < dx * dx + dy * dy < 420][shape % 6]
    rows = b"".join(b"\0" + b"".join(b"\xff\xff\xff" if white(x, y) else bytes(colour) for x in range(64)) for y in range(64))
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 64, 64, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))


async def applications(_):
    return web.json_response([{"id": i, "name": n, "image": f"image/{i}.png" if c else ""} for i, n, c in APPS])


async def image(request):
    colour = next(c for i, _, c in APPS if i == int(request.match_info["id"]))
    return web.Response(body=png(colour, int(request.match_info["id"])), content_type="image/png")


async def listing(request):
    app = int(request.match_info.get("app", 0))
    since, limit = int(request.query.get("since", 0)), int(request.query.get("limit", 100))
    found = [m for m in messages if (not app or m["appid"] == app) and (not since or m["id"] < since)]
    more = {"next": f"/message?since={found[limit - 1]['id']}"} if len(found) > limit else {}
    return web.json_response({"messages": found[:limit], "paging": more})


async def delete(request):
    messages[:] = [m for m in messages if m["id"] != int(request.match_info["id"])]
    return web.Response()


async def stream(request):
    socket = web.WebSocketResponse(heartbeat=45)
    await socket.prepare(request)
    sockets.add(socket)
    async for _ in socket:
        pass
    sockets.discard(socket)
    return socket


async def say(request):
    q = request.query
    message = {"id": max((m["id"] for m in messages), default=0) + 1, "appid": 2, "title": q.get("title", "Live"),
               "message": q.get("message", "Hello"), "priority": int(q.get("priority", 5)),
               "date": datetime.now(timezone.utc).isoformat()}
    messages.insert(0, message)
    for socket in list(sockets):
        await socket.send_json(message)
    return web.json_response({"id": message["id"], "listening": len(sockets)})


app = web.Application()
app.add_routes([web.get("/application", applications), web.get("/image/{id}.png", image), web.get("/message", listing),
                web.get("/application/{app}/message", listing), web.delete("/message/{id}", delete),
                web.get("/stream", stream), web.post("/say", say)])
if __name__ == "__main__":
    web.run_app(app, host="127.0.0.1", port=8099)
