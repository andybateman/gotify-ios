"""iPush: listens to Gotify and passes each message to the iPhone through Apple (APNs).

iOS won't let an app keep a socket open in the background, so this does the listening for it.
Messages are encrypted here and decrypted on the phone: Apple is only the postie.
"""
import asyncio
import base64
import json
import logging
import os
import re
import sqlite3
import time
from dataclasses import dataclass
from pathlib import Path

import aiohttp
import httpx
import jwt
from aiohttp import web
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

log = logging.getLogger("ipush")

APNS_HOSTS = {
    "sandbox": "https://api.sandbox.push.apple.com",  # builds run from Xcode
    "production": "https://api.push.apple.com",  # TestFlight builds
}
APNS_LIMIT = 4096  # Apple refuses anything bigger
CATCH_UP_LIMIT = 20  # after a long outage, send this many and count the rest
TOKEN_LIFE = 50 * 60  # Apple wants the JWT renewed between 20 and 60 minutes
KEEP_FOR = 2 * 24 * 3600  # how long Apple holds a push for a phone that is off


class Retry(Exception):
    """Not delivered, but worth another go. The message stays unread in our bookmark."""


@dataclass
class Device:
    token: str
    environment: str
    key: bytes


class Store:
    """Registered phones, and a bookmark for the last message dealt with."""

    def __init__(self, path):
        self.db = sqlite3.connect(path)
        self.db.executescript(
            "CREATE TABLE IF NOT EXISTS devices"
            " (token TEXT PRIMARY KEY, environment TEXT NOT NULL, key BLOB NOT NULL);"
            "CREATE TABLE IF NOT EXISTS state (name TEXT PRIMARY KEY, value INTEGER NOT NULL);"
        )

    def devices(self):
        return [Device(*row) for row in self.db.execute("SELECT token, environment, key FROM devices")]

    def add(self, device):
        with self.db:
            self.db.execute(
                "INSERT OR REPLACE INTO devices VALUES (?, ?, ?)", (device.token, device.environment, device.key)
            )

    def remove(self, token):
        with self.db:
            self.db.execute("DELETE FROM devices WHERE token = ?", (token,))

    @property
    def last_id(self):
        row = self.db.execute("SELECT value FROM state WHERE name = 'last_id'").fetchone()
        return row[0] if row else None

    @last_id.setter
    def last_id(self, value):
        with self.db:
            self.db.execute("INSERT OR REPLACE INTO state VALUES ('last_id', ?)", (value,))


def build_payload(message, key):
    """The push Apple sees: a bland placeholder, plus the real message under lock and key."""
    priority = message.get("priority") or 0
    # Same bands as the Android app: 1 to 3 quiet, 4 to 7 makes a sound, 8 and up is urgent.
    level = "passive" if priority < 4 else "active" if priority < 8 else "time-sensitive"
    aps = {
        # Shown only if the phone can't decrypt, so a broken key is visible rather than silent.
        "alert": {"title": "Gotify", "body": "New message"},
        "mutable-content": 1,
        "interruption-level": level,
    }
    if priority >= 4:
        aps["sound"] = "default"

    title = (message.get("title") or "Gotify")[:200]
    text = message.get("message") or ""
    keep = len(text)
    while True:
        body = text if keep == len(text) else text[:keep] + "…"
        clear = json.dumps(
            {"id": message["id"], "appid": message.get("appid", 0), "title": title, "message": body},
            ensure_ascii=False,
        ).encode()
        nonce = os.urandom(12)
        sealed = base64.b64encode(nonce + AESGCM(key).encrypt(nonce, clear, None)).decode()
        payload = json.dumps({"aps": aps, "e": sealed}, separators=(",", ":")).encode()
        if len(payload) <= APNS_LIMIT or keep == 0:
            return payload
        # Trim to fit. Emoji cost four bytes each, so go by the overshoot and measure again.
        keep = max(0, keep - max(1, (len(payload) - APNS_LIMIT) // 6))


class APNs:
    def __init__(self, key, key_id, team_id, topic, client=None):
        self.key, self.key_id, self.team_id, self.topic = key, key_id, team_id, topic
        self.client = client or httpx.AsyncClient(http2=True, timeout=20)
        self._jwt, self._made = None, 0.0

    def _auth(self):
        if not self._jwt or time.time() - self._made > TOKEN_LIFE:
            self._made = time.time()
            self._jwt = jwt.encode(
                {"iss": self.team_id, "iat": int(self._made)},
                self.key,
                algorithm="ES256",
                headers={"kid": self.key_id},
            )
        return self._jwt

    async def send(self, device, message):
        """True if Apple took it, False if this phone is gone for good."""
        quiet = (message.get("priority") or 0) < 4
        headers = {
            "authorization": f"bearer {self._auth()}",
            "apns-topic": self.topic,
            "apns-push-type": "alert",
            "apns-priority": "5" if quiet else "10",
            "apns-expiration": str(int(time.time()) + KEEP_FOR),
            # A retry replaces the first copy on the phone instead of repeating it.
            "apns-collapse-id": f"gotify-{message['id']}",
        }
        try:
            reply = await self.client.post(
                f"{APNS_HOSTS[device.environment]}/3/device/{device.token}",
                headers=headers,
                content=build_payload(message, device.key),
            )
        except httpx.HTTPError as error:
            raise Retry(f"could not reach Apple: {type(error).__name__}") from error
        if reply.status_code == 200:
            return True
        try:
            reason = reply.json().get("reason", "")
        except ValueError:
            reason = ""
        if reply.status_code == 410 or reason in ("BadDeviceToken", "DeviceTokenNotForTopic"):
            log.warning("Apple no longer knows device %s… (%s)", device.token[:8], reason)
            return False
        if reason == "ExpiredProviderToken":
            self._jwt = None
        # Everything else is Apple having a moment or our settings being wrong. Either way, keep the message.
        raise Retry(f"Apple said {reply.status_code} {reason}")


class Bridge:
    def __init__(self, url, client_token, store, apns):
        self.url, self.store, self.apns = url.rstrip("/"), store, apns
        self.headers = {"X-Gotify-Key": client_token}
        self.connected = False
        self.failing = False
        self.user_id = None

    async def deliver(self, message):
        # Priority 0 means "don't notify" in Gotify. It is still in the app's list.
        if (message.get("priority") or 0) > 0:
            for device in self.store.devices():
                if not await self.apns.send(device, message):
                    self.store.remove(device.token)
        self.failing = False
        self.store.last_id = message["id"]

    async def _get(self, http, path, **params):
        async with http.get(self.url + path, headers=self.headers, params=params) as reply:
            reply.raise_for_status()
            return await reply.json()

    async def missed(self, http):
        """Everything newer than the bookmark, oldest first."""
        last = self.store.last_id
        page = (await self._get(http, "/message", limit=100))["messages"]
        if last is None:
            # First run: start from now, or the phone gets the whole back catalogue.
            self.store.last_id = max((m["id"] for m in page), default=0)
            return []
        found = []
        while page:
            fresh = [m for m in page if m["id"] > last]
            found += fresh
            if len(fresh) < len(page):
                break
            page = (await self._get(http, "/message", limit=100, since=page[-1]["id"]))["messages"]
        return sorted(found, key=lambda m: m["id"])

    async def catch_up(self, http):
        missed = await self.missed(http)
        seen = {m["id"] for m in missed}
        skipped = missed[:-CATCH_UP_LIMIT]
        if skipped:
            await self.deliver(
                {
                    "id": skipped[-1]["id"],
                    "title": "Gotify",
                    "message": f"{len(skipped)} older messages arrived while iPush was away. They are in the app.",
                    # As loud as the loudest thing it stands in for.
                    "priority": max((m.get("priority") or 0) for m in skipped),
                }
            )
        for message in missed[-CATCH_UP_LIMIT:]:
            await self.deliver(message)
        return seen

    async def session(self, http):
        self.user_id = (await self._get(http, "/current/user"))["id"]
        async with http.ws_connect(self.url + "/stream", headers=self.headers, heartbeat=30) as stream:
            # Listen first, then catch up, so nothing slips through the gap between the two.
            seen = await self.catch_up(http)
            self.connected = True
            log.info("listening to %s", self.url)
            async for frame in stream:
                if frame.type is not aiohttp.WSMsgType.TEXT:
                    break
                message = json.loads(frame.data)
                if message["id"] not in seen:
                    await self.deliver(message)

    async def run(self):
        delay = 1
        async with aiohttp.ClientSession(timeout=aiohttp.ClientTimeout(total=None, connect=15)) as http:
            while True:
                started = time.monotonic()
                try:
                    await self.session(http)
                    log.warning("Gotify closed the stream")
                except Retry as error:
                    self.failing = True
                    log.error("push failed, will retry: %s", error)
                except (TimeoutError, aiohttp.ClientError, OSError) as error:
                    log.error("lost Gotify: %s", type(error).__name__)
                finally:
                    self.connected = False
                delay = 1 if time.monotonic() - started > 60 else min(delay * 2, 60)
                await asyncio.sleep(delay)


def make_app(bridge):
    async def health(_):
        devices = len(bridge.store.devices())
        # A bridge with no phone on the far side delivers nothing, so it can't call itself healthy. No phone, no ring.
        ok = bridge.connected and not bridge.failing and devices > 0
        return web.json_response(
            {"connected": bridge.connected, "push_failing": bridge.failing, "devices": devices},
            status=200 if ok else 503,
        )

    async def ready(_):
        # For Docker. It leaves the phones out, or a proxy that shuns sick containers would lock out the cure.
        return web.Response(status=200 if bridge.connected and not bridge.failing else 503)

    async def allowed(request):
        """The phone proves itself with its own Gotify client token, and must be the same Gotify user as iPush.

        Any valid token isn't enough: another user on the server would get this user's messages."""
        token = request.headers.get("X-Gotify-Key", "")
        if not token:
            return False
        # Gotify being out is our problem and not the phone's. Say 503, so the app doesn't blame a perfectly good token.
        if bridge.user_id is None:
            raise web.HTTPServiceUnavailable(text="iPush hasn't reached Gotify yet")
        try:
            async with aiohttp.ClientSession(timeout=aiohttp.ClientTimeout(total=10)) as http:
                async with http.get(bridge.url + "/current/user", headers={"X-Gotify-Key": token}) as reply:
                    if reply.status >= 500:
                        raise web.HTTPServiceUnavailable(text="Gotify is having trouble")
                    return reply.status == 200 and (await reply.json())["id"] == bridge.user_id
        except (TimeoutError, aiohttp.ClientError) as error:
            raise web.HTTPServiceUnavailable(text="iPush can't reach Gotify") from error

    async def register(request):
        if not await allowed(request):
            raise web.HTTPUnauthorized(text="Not a client token for this Gotify user")
        try:
            data = await request.json()
            device = Device(data["token"].lower(), data["environment"], base64.b64decode(data["key"], validate=True))
        except (ValueError, KeyError, TypeError, AttributeError):
            raise web.HTTPBadRequest(text="Expected token, environment and key")
        if (
            not re.fullmatch(r"[0-9a-f]{64,200}", device.token)
            or device.environment not in APNS_HOSTS
            or len(device.key) != 32
        ):
            raise web.HTTPBadRequest(text="Bad token, environment or key")
        bridge.store.add(device)
        log.info("registered device %s… (%s)", device.token[:8], device.environment)
        return web.json_response({"registered": True})

    async def unregister(request):
        if not await allowed(request):
            raise web.HTTPUnauthorized(text="Not a client token for this Gotify user")
        bridge.store.remove(request.match_info["token"].lower())
        return web.json_response({"registered": False})

    app = web.Application(client_max_size=8192)
    app.add_routes(
        [
            web.get("/health", health),
            web.get("/ready", ready),
            web.post("/devices", register),
            web.delete("/devices/{token}", unregister),
        ]
    )
    return app


async def main():
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    logging.getLogger("httpx").setLevel(logging.WARNING)  # it logs URLs, and ours contain the device token
    env = os.environ
    data = Path(env.get("DATA_DIR", "/data"))
    apns = APNs(
        Path(env["APNS_KEY_FILE"]).read_text(), env["APNS_KEY_ID"], env["APNS_TEAM_ID"], env["APNS_TOPIC"]
    )
    token = Path(env["GOTIFY_CLIENT_TOKEN_FILE"]).read_text().strip()
    bridge = Bridge(env.get("GOTIFY_URL", "http://gotify"), token, Store(data / "ipush.db"), apns)
    runner = web.AppRunner(make_app(bridge), access_log=None)
    await runner.setup()
    await web.TCPSite(runner, port=int(env.get("PORT", "8080"))).start()
    await bridge.run()


if __name__ == "__main__":
    asyncio.run(main())
