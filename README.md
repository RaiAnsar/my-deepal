# My Deepal

An independent companion for **Deepal / Changan** vehicles. [Get the Android APK or open the web app](https://acefina.com/apps/my-deepal). Choose your account region, enter your email and confirm your code. Self-hosting is optional. The native iPhone app includes widgets, Live Activities and Siri Shortcuts. Android and Safari users can try the mobile dashboard. The reference vehicle is a Deepal S05 REEV in Pakistan.

<p align="center">
  <img src="docs/screenshots/dashboard.png" alt="iPhone dashboard with Start and Stop controls" width="260" />
  &nbsp;&nbsp;
  <img src="docs/screenshots/charging-management.png" alt="Charge limit and scheduled charging" width="260" />
  &nbsp;&nbsp;
  <img src="docs/screenshots/energy.png" alt="Energy use and estimated cost by day" width="260" />
</p>

See the [Android and iPhone community beta guide](docs/COMMUNITY.md) for APK access, Safari installation, account regions, pairing and supported charging controls.

## Native iPhone highlights

- **Vehicle dashboard** — See total range, lock status, odometer, electric and petrol range, charge current and ETA next to an S05 illustration that reflects reported openings. Tap **Tires** for wheel pressures and the roof lock control. Low pressure brings this view up automatically.
- **Energy** — Explore individual drives and charging visits, daily and weekly totals, distance and estimated electricity costs in your currency. Tap a drive to mark it **EV only**. Tap the odometer or gauges on the dashboard to jump to the log.
- **Remote Controls** — Lock/unlock, windows, trunk, flash headlights, sound horn, cabin climate (with custom Heat/Cool presets and target temperature stepper), driver & passenger seat heating/ventilation, and steering wheel heating (dynamically filtered by your car's reported capability list).
- **Charging** — Open **Energy → Charging** to view the reported limit and charging window. Controls depend on the vehicle and gateway. Check the next report after changing a setting.
- **Home Screen, Lock Screen & Mac Desktop Widgets** — Small Home Screen widget (automatically available on macOS via iPhone Continuity Widgets), Lock Screen circular/rectangular/inline widgets, and a **Charging Live Activity** with Dynamic Island progress.
- **Siri & Shortcuts** — Built-in App Intents for heating/cooling the cabin, locking/unlocking, closing windows, checking battery/lock status, and finding your car.
- **Proactive Push Alerts** — A Cloudflare Durable Object for each owner monitors the car and sends APNs alerts for charging started/completed/interrupted, left unlocked/open past grace period, low tire pressure, warning lights, low battery/fuel, low key-fob battery, and cabin ready.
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
├── android/                # Android dashboard wrapper and APK build script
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
├── adb/                    # Read-only head-unit summaries and offline tests
└── DESIGN.md               # iOS design system tokens & asset provenance
```

## Hosted beta

The public Android app, Safari dashboard and native iOS Release build share one service with separate account storage. Each verified account can link one vehicle. The service accepts only the latest sign-in. Read the [community guide](docs/COMMUNITY.md) for privacy, deletion and supported controls. Control PINs and PIN-based commands are available only in private installations.

## Quick Start (Self-Hosting)

### Prerequisites

- A [Cloudflare](https://dash.cloudflare.com/) account and Node.js 22.19 or later. This service uses SQLite-backed Durable Objects, available on the [Workers Free and Paid plans](https://developers.cloudflare.com/durable-objects/platform/pricing/). Usage limits apply.
- For the native iPhone app only, Xcode with iOS 26 SDK and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)
- Apple signing for native iPhone builds. The Android and Safari clients do not require Xcode or an Apple developer account.

### 1. Deploy the Companion Service (`service/`)

```bash
cd service
npm ci
cp -n wrangler.example.jsonc wrangler.jsonc
npx wrangler login
```

Edit `service/wrangler.jsonc` with your vehicle's sales `COUNTRY` code (e.g. `NO`, `AU`, `TH`, `PK`, `GB`) and gateway `ENVIRONMENT` (`release_eu`, `release_ase`, etc.), then set your app bearer token and deploy:

```bash
# Generate a strong random token and save it as a Worker secret
openssl rand -hex 32
npx wrangler secret put APP_TOKEN

# Deploy to Cloudflare Workers
npx wrangler deploy
```

Android and Safari users can now [connect to the Worker](docs/COMMUNITY.md#pair-your-car). Keep the Worker address and access token private. Update an existing Worker before updating the phone app so the phone can verify climate changes.

#### Optional push notifications and charging Live Activities

Create an APNs `.p8` key in the Apple Developer portal, then store the four APNs secrets on your Worker:

```bash
npx wrangler secret put APNS_KEY < AuthKey_XXXXXXXXXX.p8
npx wrangler secret put APNS_KEY_ID      # 10-character Key ID
npx wrangler secret put APNS_TEAM_ID     # 10-character Apple Team ID
npx wrangler secret put APNS_TOPIC       # Your bundle ID, e.g. com.yourname.mydeepal
```

For separate development and production keys, use the production topic key above and add `APNS_SANDBOX_KEY` and `APNS_SANDBOX_KEY_ID` for development. TestFlight uses production.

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

Select your iPhone as the destination in Xcode and run the **Debug** configuration (`⌘R`). The **Release** configuration uses `Config/Distribution.xcconfig` for the public hosted beta and ignores private overrides and build tokens.

> **Offline UI Preview (No Car Required):** In Xcode, edit the `MyDeepal` scheme and add `-fixture` to *Arguments Passed On Launch* to run the full UI offline with sample vehicle data. Optional variants: `-fixtureVariant parked`, `-fixtureVariant alarm`, `-fixtureVariant stale`.

### 3. Sign In Once

Open **My Deepal** on your iPhone, tap **Sign in**, choose the account gateway and sales country, then enter the email address registered on your Changan/Deepal account to receive a one-time code.

> **Important:** Signing in signs out the official manufacturer app on that account because Changan permits only one active login per account. If you want both apps active, share vehicle access to a secondary Changan account and sign My Deepal in with that account.

To enable lock/unlock, windows, and trunk controls, save your 6-digit remote-control PIN once under **Settings → Control PIN** (verified against the car and stored only in your Durable Object).

## Energy and mileage

Open **Energy** or tap the odometer on **Car**. Choose **Day** or **Week**, then tap the date to browse the calendar. Tap a bar to see that day's visits. **Settings → Electricity cost** and the sliders on **Energy** open the same editor. Enter the usable battery capacity in kWh and select a currency. A blank price leaves costs unset. Zero means free electricity. Changing the tariff recalculates every estimate at the new rate without converting currencies.

- **Drives** use unplugged power-on sessions as a proxy for trips. A stationary session can appear here. The service cannot confirm that the range extender stayed off. Open a visit and turn on **EV only** for drives you know were fully electric.
- **Charging** groups readings while plugged in. A pause during a visit stays with that charge. The net battery increase and the net decrease on drives are separate views of energy and are never added together.
- A ten-point drop on a 20 kWh usable pack gives an estimated 2 kWh. Multiplying by the selected price gives the estimated electricity cost. These estimates exclude charging losses, fees and petrol. Percentage changes can miss small trips, especially between polls. Day boundaries use the phone’s calendar. Observed changes across midnight are apportioned by time. Visit details show the full session.
- The iPhone merges up to 400 recent history entries per refresh and keeps up to 180 days locally per service URL, including across app token changes. Long gaps during activity split the log. Partial visits show observed readings only. Period mileage starts with the first available reading and needs two readings. On older Workers only phone observations provide mileage. Updating the Worker adds odometer readings to new history entries. Neither fetching history nor changing the price wakes the vehicle.

See the [EV-only view](docs/screenshots/ev.png), [charging log](docs/screenshots/charges.png), [price editor](docs/screenshots/rate.png) and [low tire warning](docs/screenshots/alarm-dark.png) with sample data.

For the offline demo, launch with `-fixture -fixtureTab energy`. Add `-fixtureCharges`, `-fixtureEV`, `-fixtureDay`, `-fixtureRate`, or `-fixtureVariant unpriced` to inspect a particular state. Prices, capacities and drives in fixtures are examples.

## Read-only Android head-unit summary

With the vehicle parked and an already authorized ADB connection, run `python3 adb/snapshot.py`. If multiple devices are attached, select the head unit with `ADB_SERIAL=<serial>`. You can supply its known IPv4 address and port as a positional argument. Each read has a 12-second timeout. No device settings are changed.

Each run creates a private folder in `dumps/` with `SUMMARY.txt` and `snapshot.json`. Use `python3 adb/snapshot.py --compare dumps/<previous>/snapshot.json` to see changes to Android version, build, display, available memory and storage. A partial report exits with code 2. The summary omits device serials, addresses, app lists, raw logs, settings and screenshots.

## Running Tests

```bash
# From the repository root, all offline
(cd service && npm test)
(cd ios/Packages/DeepalKit && swift test)
python3 -m unittest discover -s adb
```

## Security Notes

- **Never commit** `ios/Config/Secrets.xcconfig`, `service/wrangler.jsonc` (if it contains your account ID), `.p8` push keys, or session files. All of these are listed in `.gitignore`.
- The static dashboard and `GET /v1/health` are public. Every other API route requires `Authorization: Bearer <APP_TOKEN>` verified with constant-time SHA-256 comparison (`crypto.subtle.timingSafeEqual`).
- A native build made with your personal service URL and app token contains both values. Keep it private. Distribute only builds with those settings blank.
- Your Changan OAuth tokens, signing keys, and 6-digit vehicle control PIN remain inside your own Cloudflare Durable Object and are never embedded in the iOS app binary.

## Disclaimer & Credits

**My Deepal** is an independent, unofficial open-source project. It is not made, endorsed, or supported by Deepal or Changan. Use at your own risk.

- The Changan/Deepal REST & MQTT protocol implementation (`service/src/deepal/`) and the overhead S05 vehicle graphic (`CarTop`) are derived from [homey-deepal](https://github.com/hrkvalvik/homey-deepal) by **hrkvalvik**, built on [ha-deepal-alternative](https://github.com/Sunek0/ha-deepal-alternative) by **Sunek0** and contributors — both under the MIT License.
- The layered S05 side view in `Assets.xcassets/S05` comes from [ha-deepal-alternative](https://github.com/Sunek0/ha-deepal-alternative) under the MIT License. See [the bundled notice](ios/MyDeepal/Resources/S05-LICENSE.txt). The [S05 Companion](https://github.com/rmxs/deepal-S05-Companion) inspired the dashboard layout and energy views.
- Generic fault code descriptions (`ios/MyDeepal/Resources/TroubleCodes.json`) come from [dtc-database](https://github.com/Wal33D/dtc-database) by **Wal33D**, under the MIT License (notice in `TroubleCodes-LICENSE.txt`).

## License

[MIT](LICENSE) © 2026 Rai Ansar
