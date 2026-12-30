# Gotify for iPhone, with real push

<!-- Project metadata: read by the project tools, hidden when the README is rendered.
**Keywords:** Gotify, iOS app, iPhone, push notifications, APNs, SwiftUI, Swift, iPush, notification bridge, WebSocket, Notification Service Extension, end-to-end encryption, Xcode, Apple Developer, Docker, Tailscale, self-hosted, home lab alerts, Python, communication notifications
**Status:** Active
**Start Date:** 2026-12-30
**Last Updated:** 2026-12-30
-->

An iPhone app for a [Gotify](https://gotify.net) server you run yourself, and the small server that gets its alerts to a locked phone.

| Folder | What it is |
|---|---|
| [`ios/`](ios) | **The client.** A SwiftUI app and the extension that decrypts each alert |
| [`ipush/`](ipush) | **The server.** iPush, one Python file in a container beside Gotify |

This is a personal project, not an official Gotify one, and it isn't on the App Store. You build it with your own Apple Developer account.

## Why it needs a server

Gotify's Android app holds a connection open in the background. iOS doesn't allow that: an alert for a closed app has to come through Apple's push service (APNs), and Gotify doesn't talk to APNs. iPush does the listening instead.

```mermaid
flowchart LR
    A[Your scripts] --> G[Gotify]
    G -->|WebSocket| P[iPush]
    P -->|encrypted| N[Apple APNs]
    N -->|encrypted| X[iPhone extension]
    X -->|decrypted on the phone| L[Lock screen]
    G <-->|when the app is open| C[iPhone app]
```

- **Apple can't read your messages.** iPush encrypts each one with AES-256-GCM, using a key your phone made. Apple sees that there was an alert, when, and how urgent.
- **No relay in the middle.** iPush talks straight to Apple with your own key.
- **Gotify can stay private.** The phone needs to reach Gotify and iPush to set up and to browse messages, over a VPN such as Tailscale if you like. Alerts arrive without it.
- **Nothing lost in an outage.** iPush remembers the last message it handled and catches up. After a long gap it sends the newest 20 and tells you how many older ones are in the app.

## What the app does

- Messages from every app or just one, live while it's open
- Markdown, links and Gotify's click links
- Each Gotify app's own icon on its alerts
- Delete, which deletes from Gotify itself
- Tap an alert to open its message

Priority sets how loud an alert is:

| Gotify priority | On the iPhone |
|---|---|
| 0 | No alert, only in the list |
| 1 to 3 | Arrives silently |
| 4 to 7 | Makes a sound |
| 8 and up | Time Sensitive |

## Setting it up

You need a Mac with Xcode 27 and [XcodeGen](https://github.com/yonaskolb/XcodeGen), an iPhone on iOS 26 or later, a paid Apple Developer membership (free accounts can't use push), and Gotify running in Docker. It has been used with Gotify 3.2.0.

### 1. Get a push key from Apple

In the [developer portal](https://developer.apple.com/account/resources/authkeys/list), create a key with **Apple Push Notifications service** ticked. Press **Configure** and set the environment to **Sandbox & Production**, then check it on the key's own page afterwards. It can't be changed later, and a sandbox key only works for apps installed from Xcode.

Download the `.p8` file (Apple gives you one chance) and note the Key ID.

### 2. Start iPush

In Gotify, create a client called `iPush`. Then:

```sh
git clone https://github.com/andybateman/gotify-ios && cd gotify-ios
cp .env.example .env                      # fill in the three values
mkdir -m 700 secrets
cp ~/Downloads/AuthKey_XXXXXXXXXX.p8 secrets/apns.p8
nano secrets/gotify_client_token          # paste the iPush client token
chmod 600 secrets/*
docker compose up -d --build ipush
curl localhost:8091/health
```

`"connected": true` means it can hear Gotify. Already have Gotify in another stack? Copy the `ipush` service from [`compose.yaml`](compose.yaml) into it, and set `GOTIFY_URL`.

The app insists on **https** for both servers, so put a reverse proxy or Tailscale Serve in front of them.

### 3. Install the app

```sh
cd ios
cat > Local.xcconfig <<EOF
APP_ID = com.yourname.gotify
DEVELOPMENT_TEAM = ABCDE12345
EOF
xcodegen && open Gotify.xcodeproj
```

Pick your iPhone and press Run. For later updates, `./install.sh <device id>` builds and installs in one go, and stamps the build number shown in Settings.

In Gotify, create a second client called `iPhone`, **under the same user as `iPush`**. Enter both server addresses and that token in the app's settings, and press **Save and register**.

Lock the phone and send yourself something:

```sh
curl "https://gotify.example.com/message?token=APP_TOKEN" -F "title=Hello" -F "message=From the server room" -F "priority=5"
```

## If alerts don't arrive

| What you see | Likely cause |
|---|---|
| `/health` says `"connected": false` | Wrong `GOTIFY_URL` or client token |
| `"push_failing": true` | Apple said no. `docker compose logs ipush` gives its reason, such as `BadEnvironmentKeyInToken` for a sandbox-only key |
| `"devices": 0` | The phone isn't registered: open the app and press **Save and register** |
| "refused the client token" in the app | The token is wrong, or belongs to a different Gotify user from iPush's |
| Alerts only say "New message" | The phone couldn't decrypt it: register again |

`/health` returns 503 whenever alerts can't get through, so point a monitor at it. An alert system that fails quietly is the worst kind.

## Security notes

- iPush keeps device tokens and their encryption keys in `data/ipush`. Treat that folder, and `secrets`, as private.
- Registering a phone takes a client token for the same Gotify user as iPush's own.
- The app sends its token only over https, and keeps it in the iOS Keychain.

## Working on it

```sh
pip install -r ipush/requirements.txt pytest && python -m pytest ipush    # against a pretend Gotify and Apple
python ios/dev/fake_gotify.py                                             # sample messages for the simulator
```

GitHub Actions runs the tests, builds the container and compiles the app on every push.

## Credits and licence

[MIT](LICENSE). The Gotify logo is by the [Gotify project](https://github.com/gotify/logo) under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), cropped and recoloured here. The original Go gopher was designed by Renee French.
