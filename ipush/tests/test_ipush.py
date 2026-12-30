"""Runs the bridge against a pretend Gotify and a pretend Apple. No real keys, no real phones."""
import asyncio
import base64
import json
import os
import sys
from pathlib import Path

import httpx
import pytest
from aiohttp import web
from aiohttp.test_utils import TestClient, TestServer
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

sys.path.insert(0, str(Path(__file__).parents[1]))
import ipush

KEY = bytes(range(32))
TOKEN = "ab" * 32
SEAL = (
    "AAAAAAAAAAAAAAAAdZ7cupcWo4okiItUaFz4/fB5dmAEoUJb6erf5ufFfXQMPoXXX4LLJB/jU5ikvRov"
    "zmJj3FlTDcAi003j4UAhiskbVm+xvTmMtqkjWIadauRqYTorZwmdMe9hg6L//Tt5"
)


def unseal(payload, key=KEY):
    raw = base64.b64decode(json.loads(payload)["e"])
    return json.loads(AESGCM(key).decrypt(raw[:12], raw[12:], None))


def msg(id, priority=5, text="hello"):
    return {"id": id, "appid": 1, "title": "Backups", "message": text, "priority": priority}


class Gotify:
    """Just enough of the real API: history, a stream, and who a token belongs to."""

    def __init__(self):
        self.messages, self.sockets = [], []
        self.users = {"mine": 1, "phone": 1, "stranger": 2}

    async def user(self, request):
        user = self.users.get(request.headers.get("X-Gotify-Key"))
        return web.json_response({"id": user}) if user else web.Response(status=401)

    async def history(self, request):
        since = int(request.query.get("since", 0))
        found = [m for m in reversed(self.messages) if not since or m["id"] < since]
        return web.json_response({"messages": found[: int(request.query["limit"])]})

    async def stream(self, request):
        socket = web.WebSocketResponse()
        await socket.prepare(request)
        self.sockets.append(socket)
        async for _ in socket:
            pass
        return socket

    async def post(self, message):
        self.messages.append(message)
        for socket in self.sockets:
            if not socket.closed:
                await socket.send_json(message)

    def app(self):
        app = web.Application()
        app.add_routes(
            [web.get("/current/user", self.user), web.get("/message", self.history), web.get("/stream", self.stream)]
        )
        return app


class Apple:
    def __init__(self):
        self.sent, self.replies = [], []

    def __call__(self, request):
        status, reason = self.replies.pop(0) if self.replies else (200, "")
        if status == 200:
            self.sent.append((request, unseal(request.content)))
        return httpx.Response(status, json={"reason": reason} if reason else {})

    @property
    def ids(self):
        return [body["id"] for _, body in self.sent]


async def until(check):
    for _ in range(300):
        if check():
            return
        await asyncio.sleep(0.02)
    raise AssertionError("timed out")


def with_bridge(test, tmp_path, monkeypatch, before=(), last_id=None):
    """Start everything, run the test, tidy up."""
    real_sleep = asyncio.sleep
    monkeypatch.setattr(ipush.asyncio, "sleep", lambda s: real_sleep(min(s, 0.02)))

    async def go():
        gotify, apple = Gotify(), Apple()
        gotify.messages += before
        pem = ec.generate_private_key(ec.SECP256R1()).private_bytes(
            serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()
        )
        store = ipush.Store(tmp_path / "t.db")
        store.add(ipush.Device(TOKEN, "sandbox", KEY))
        if last_id is not None:
            store.last_id = last_id
        apns = ipush.APNs(pem, "KID", "TEAM", "topic", httpx.AsyncClient(transport=httpx.MockTransport(apple)))
        async with TestServer(gotify.app()) as server:
            bridge = ipush.Bridge(str(server.make_url("/")), "mine", store, apns)
            task = asyncio.create_task(bridge.run())
            try:
                await test(gotify, apple, bridge)
            finally:
                task.cancel()

    asyncio.run(go())


@pytest.mark.parametrize("priority,level,sound", [(1, "passive", False), (5, "active", True), (8, "time-sensitive", True)])
def test_priority_bands(priority, level, sound):
    aps = json.loads(ipush.build_payload(msg(1, priority), KEY))["aps"]
    assert aps["interruption-level"] == level and ("sound" in aps) == sound


@pytest.mark.parametrize("text", ["x" * 20000, "🐹" * 8000, '"\\\n' * 5000])
def test_long_messages_fit(text):
    payload = ipush.build_payload(msg(1, text=text), KEY)
    assert 3500 < len(payload) <= 4096
    assert unseal(payload)["message"].endswith("…")


def test_apple_cannot_read_it():
    payload = ipush.build_payload(msg(1, text="the back door is open"), KEY)
    assert b"door" not in payload and b"Backups" not in payload


def test_seal_matches_the_app(monkeypatch):
    """ios/Tests/main.swift opens this same seal. Change the recipe at one end only and one of us will squeal."""
    monkeypatch.setattr(ipush.os, "urandom", bytes)
    message = {"id": 7, "appid": 3, "title": "Backups", "message": "Kererū on the line 🐹", "priority": 5}
    assert json.loads(ipush.build_payload(message, KEY))["e"] == SEAL


def test_live_message(tmp_path, monkeypatch):
    async def test(gotify, apple, bridge):
        await until(lambda: bridge.connected)
        assert apple.sent == []  # first run doesn't replay history
        await gotify.post(msg(2))
        await gotify.post(msg(3, priority=0))
        await gotify.post(msg(4))
        await until(lambda: len(apple.sent) == 2)
        assert apple.ids == [2, 4]
        request = apple.sent[0][0]
        assert request.url.path == f"/3/device/{TOKEN}" and "sandbox" in request.url.host
        assert request.headers["apns-topic"] == "topic"

    with_bridge(test, tmp_path, monkeypatch, before=[msg(1)])


def test_catches_up_and_counts_the_rest(tmp_path, monkeypatch):
    async def test(gotify, apple, bridge):
        await until(lambda: bridge.connected)
        assert apple.ids == list(range(240, 261))  # one summary, then the newest 20
        assert "230 older messages" in apple.sent[0][1]["message"]

    with_bridge(test, tmp_path, monkeypatch, before=[msg(i) for i in range(1, 261)], last_id=10)


def test_reconnects_without_losing_or_repeating(tmp_path, monkeypatch):
    async def test(gotify, apple, bridge):
        await until(lambda: bridge.connected)
        gotify.messages.append(msg(5))  # arrives while the socket is on its way down
        await gotify.sockets[0].close()
        await until(lambda: len(gotify.sockets) == 2 and bridge.connected)
        await gotify.post(msg(6))
        await until(lambda: 6 in apple.ids)
        assert apple.ids == [5, 6]

    with_bridge(test, tmp_path, monkeypatch, last_id=4)


def test_apple_outage_keeps_the_message(tmp_path, monkeypatch):
    async def test(gotify, apple, bridge):
        await until(lambda: bridge.connected)
        apple.replies = [(503, "ServiceUnavailable"), (403, "ExpiredProviderToken")]
        await gotify.post(msg(1))
        await until(lambda: apple.ids == [1])
        await until(lambda: bridge.connected and not bridge.failing)

    with_bridge(test, tmp_path, monkeypatch, last_id=0)


def test_forgets_dead_phones(tmp_path, monkeypatch):
    async def test(gotify, apple, bridge):
        await until(lambda: bridge.connected)
        apple.replies = [(410, "Unregistered")]
        await gotify.post(msg(1))
        await until(lambda: bridge.store.devices() == [])
        async with TestClient(TestServer(ipush.make_app(bridge))) as client:
            assert (await client.get("/health")).status == 503  # nobody left to tell
            assert (await client.get("/ready")).status == 200  # but still open for a phone to come back

    with_bridge(test, tmp_path, monkeypatch, last_id=0)


def test_gotify_outage_is_not_the_phones_fault(tmp_path, monkeypatch):
    async def test(gotify, apple, bridge):
        await until(lambda: bridge.connected)
        async with TestClient(TestServer(ipush.make_app(bridge))) as client:

            async def post():
                return (await client.post("/devices", json={}, headers={"X-Gotify-Key": "phone"})).status

            url, bridge.url = bridge.url, "http://127.0.0.1:1"
            assert await post() == 503
            bridge.url, bridge.user_id = url, None
            assert await post() == 503

    with_bridge(test, tmp_path, monkeypatch)


def test_registration(tmp_path, monkeypatch):
    async def test(gotify, apple, bridge):
        await until(lambda: bridge.connected)
        good = {"token": "CD" * 32, "environment": "production", "key": base64.b64encode(os.urandom(32)).decode()}
        async with TestClient(TestServer(ipush.make_app(bridge))) as client:

            async def post(token, body):
                return (await client.post("/devices", json=body, headers={"X-Gotify-Key": token})).status

            assert await post("", good) == 401
            assert await post("nonsense", good) == 401
            assert await post("stranger", good) == 401  # valid token, wrong person
            assert len(bridge.store.devices()) == 1
            for bad in ({}, [], good | {"token": "../x"}, good | {"environment": "moon"}, good | {"key": "c2hvcnQ="}):
                assert await post("phone", bad) == 400
            assert await post("phone", good) == 200
            assert len(bridge.store.devices()) == 2
            reply = await client.delete("/devices/" + "cd" * 32, headers={"X-Gotify-Key": "phone"})
            assert reply.status == 200 and len(bridge.store.devices()) == 1
            assert (await client.get("/health")).status == 200

    with_bridge(test, tmp_path, monkeypatch)
