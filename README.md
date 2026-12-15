# My Deepal

An open-source, self-hosted native iOS companion app, WidgetKit/Live Activity suite, Siri Shortcuts integration, and Cloudflare Workers backend for **Deepal / Changan** vehicles (tested on the Deepal S05 REEV).

<p align="center">
  <img src="docs/screenshots/light.png" alt="My Deepal Light Mode" width="260" />
  &nbsp;&nbsp;
  <img src="docs/screenshots/dark.png" alt="My Deepal Dark Mode" width="260" />
  &nbsp;&nbsp;
  <img src="docs/screenshots/alarm-dark.png" alt="My Deepal Active Alerts" width="260" />
</p>

## Highlights

- **50/50 Vehicle Dashboard** — EV battery %, electric range, live AC/DC charging amperage & ETA, fuel level, and combined total range on the left; nose-up overhead vehicle view with 4-corner tire PSI and roof lock control on the right.
- **Remote Controls** — Lock/unlock, windows, trunk, flash headlights, sound horn, cabin climate (with custom Heat/Cool presets and target temperature stepper), driver & passenger seat heating/ventilation, and steering wheel heating (dynamically filtered by your car's reported capability list).
- **Home Screen, Lock Screen & Mac Desktop Widgets** — Small Home Screen widget (automatically available on macOS via iPhone Continuity Widgets), Lock Screen circular/rectangular/inline widgets, and a **Charging Live Activity** with Dynamic Island progress.
- **Siri & Shortcuts** — Built-in App Intents for heating/cooling the cabin, locking/unlocking, closing windows, checking battery/lock status, and finding your car.
- **Proactive Push Alerts** — Self-hosted Cloudflare Durable Object monitors the car and sends APNs alerts for charging started/completed/interrupted, left unlocked/open past grace period, low tire pressure, warning lights, low battery/fuel, low key-fob battery, and cabin ready.
- **OBD Diagnostics Tab** — With a Bluetooth LE ELM327 dongle in the OBD port: live 12 V battery voltage (and the last resting reading), fault codes with plain-language meanings, range-extender engine speed, power, load and coolant, and per-drive distance, estimated petrol use and km/L. Read-only by design: the app can send dongle settings, OBD service 01 reads and the three code-reading services, nothing else, and it stops reading once the car has stood still for 3 minutes.
- **Sleep-Safe Polling** — Normal background reads never wake a sleeping car; manual wake is rate-limited to once every 5 minutes.
- **Adaptive Light & Dark Mode** — Follows iPhone appearance by default (`Match iPhone`), with explicit `Light` and `Dark` overrides in Settings and full Dynamic Type / VoiceOver support.

## Architecture

```
┌─────────────────────────┐          Bearer token          ┌──────────────────────────────────┐
│  My Deepal iOS App      │ ◄────────────────────────────► │  Cloudflare Worker +             │
│  • SwiftUI + DeepalKit  │         HTTPS / JSON           │  Durable Object (`service/`)     │
│  • Widgets & Live Act.  │ ◄─────── APNs Push ─────────── │  • Owns the single Changan login │
│  • Siri App Intents     │                                │  • Adaptive MQTT/REST polling    │
└─────────────────────────┘                                │  • Alert rules & signed commands │
                                                           └────────────────┬─────────────────┘
                                                                            │ REST + MQTT 5
                                                                            ▼
                                                           ┌──────────────────────────────────┐
                                                           │  Changan / Deepal Cloud          │
                                                           └──────────────────────────────────┘
```

### Why a Cloudflare Durable Object?

Changan accounts allow **one active session at a time** — tokens expire hourly, and signing in from a second client logs the first one out. A single Durable Object owns and refreshes the session, keeps polling cleanly in the background, stores your 6-digit control PIN encrypted in Worker storage (never on the phone), and exposes a simple bearer-token API to your iOS app, widgets, and Siri intents.

## Repository Layout

```
.
├── service/                # Cloudflare Worker + Durable Object (Node.js / ESM)
│   ├── src/                # HTTP API, Durable Object, alert rules, APNs, Live Activities
│   ├── src/deepal/         # Changan REST & MQTT 5 client (MIT, from homey-deepal)
│   ├── test/               # Offline unit tests (`npm test`)
│   └── wrangler.example.jsonc
├── ios/                    # Native SwiftUI app + WidgetKit / ActivityKit extensions
│   ├── MyDeepal/           # Main app views, state model, push & Siri App Intents
│   ├── MyDeepalWidgets/    # Home/Lock Screen BatteryWidget & ChargingLiveActivity
│   ├── Packages/DeepalKit/ # Shared Swift package (API client, models, formatting, tests)
│   ├── Config/             # `App.xcconfig` defaults + `Secrets.example.xcconfig`
│   ├── Fixtures/           # Offline fixture data (`-fixture` debug launch argument)
│   └── project.yml         # XcodeGen project specification
└── DESIGN.md               # iOS design system tokens & asset provenance
```

## Quick Start (Self-Hosting)

### Prerequisites

- A [Cloudflare](https://dash.cloudflare.com/) account (Workers Paid plan for SQLite-backed Durable Objects) and Node.js 20+
- Xcode with iOS 26 SDK and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)
- An Apple Developer account (required for installing on a physical iPhone and optional APNs push / Live Activities)

### 1. Deploy the Companion Service (`service/`)

```bash
cd service
npm install
cp wrangler.example.jsonc wrangler.jsonc
```

Edit `service/wrangler.jsonc` with your vehicle's sales `COUNTRY` code (e.g. `NO`, `AU`, `TH`, `PK`, `GB`) and gateway `ENVIRONMENT` (`release_eu`, `release_ase`, etc.), then set your app bearer token and deploy:

```bash
# Generate a strong random token and save it as a Worker secret
openssl rand -hex 32
npx wrangler secret put APP_TOKEN

# Deploy to Cloudflare Workers
npx wrangler deploy
```

#### Optional: Enable Push Notifications & Charging Live Activities

Create an APNs `.p8` key in the Apple Developer portal, then store the four APNs secrets on your Worker:

```bash
npx wrangler secret put APNS_KEY < AuthKey_XXXXXXXXXX.p8
npx wrangler secret put APNS_KEY_ID      # 10-character Key ID
npx wrangler secret put APNS_TEAM_ID     # 10-character Apple Team ID
npx wrangler secret put APNS_TOPIC       # Your bundle ID, e.g. com.yourname.mydeepal
```

### 2. Build the iOS App (`ios/`)

```bash
cd ios
cp Config/Secrets.example.xcconfig Config/Secrets.xcconfig
```

Fill in `ios/Config/Secrets.xcconfig` (this file is gitignored):

```xcconfig
BUNDLE_ID_PREFIX = com.yourname
DEVELOPMENT_TEAM = ABCDE12345
SERVICE_URL = https:/$()/my-deepal.your-subdomain.workers.dev
APP_TOKEN = paste-the-app-token-here
```

Generate the Xcode project and open it:

```bash
xcodegen generate
open MyDeepal.xcodeproj
```

Select your iPhone as the destination in Xcode and run (`⌘R`).

> **Offline UI Preview (No Car Required):** In Xcode, edit the `MyDeepal` scheme and add `-fixture` to *Arguments Passed On Launch* to run the full UI offline with sample vehicle data. Optional variants: `-fixtureVariant parked`, `-fixtureVariant alarm`, `-fixtureVariant stale`.

### 3. Sign In Once

Open **My Deepal** on your iPhone, tap **Sign in**, and enter the email address registered on your Changan/Deepal account to receive a one-time code.

> **Important:** Signing in signs out the official manufacturer app on that account because Changan permits only one active login per account. If you want both apps active, share vehicle access to a secondary Changan account and sign My Deepal in with that account.

To enable lock/unlock, windows, and trunk controls, save your 6-digit remote-control PIN once under **Settings → Control PIN** (verified against the car and stored only in your Durable Object).

## Running Tests

```bash
# Backend service tests (offline)
cd service && npm test

# Shared Swift package tests (offline)
cd ios/Packages/DeepalKit && swift test
```

## Security Notes

- **Never commit** `ios/Config/Secrets.xcconfig`, `service/wrangler.jsonc` (if it contains your account ID), `.p8` push keys, or session files. All of these are listed in `.gitignore`.
- Every endpoint on the Worker (except `GET /v1/health`) requires `Authorization: Bearer <APP_TOKEN>` verified with constant-time SHA-256 comparison (`crypto.subtle.timingSafeEqual`).
- Your Changan OAuth tokens, signing keys, and 6-digit vehicle control PIN remain inside your own Cloudflare Durable Object and are never embedded in the iOS app binary.

## Disclaimer & Credits

**My Deepal** is an independent, unofficial open-source project. It is not made, endorsed, or supported by Deepal or Changan. Use at your own risk.

- The Changan/Deepal REST & MQTT protocol implementation (`service/src/deepal/`) and the overhead S05 vehicle graphic (`CarTop`) are derived from [homey-deepal](https://github.com/hrkvalvik/homey-deepal) by **hrkvalvik**, built on [ha-deepal-alternative](https://github.com/Sunek0/ha-deepal-alternative) by **Sunek0** and contributors — both under the MIT License.
- Generic fault code descriptions (`ios/MyDeepal/Resources/TroubleCodes.json`) come from [dtc-database](https://github.com/Wal33D/dtc-database) by **Wal33D**, under the MIT License (notice in `TroubleCodes-LICENSE.txt`).

## License

[MIT](LICENSE) © 2026 Rai Ansar
