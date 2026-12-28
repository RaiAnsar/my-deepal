# My Deepal

Check your Deepal’s range, warm the cabin, follow a charge and see what each drive cost in electricity and petrol. My Deepal is an independent companion for Deepal and Changan owners, with native apps for **iPhone** and **Android** and a [web dashboard](https://deepal.raiansar.workers.dev/).

**[Join TestFlight](https://testflight.apple.com/join/qzq5k8CU)** · **[Download Android APK](https://acefina.com/apps/my-deepal/android/apk)** · [Setup guide](docs/COMMUNITY.md) · [Screenshots](docs/screenshots/README.md) · [Self-hosting](#quick-start-self-hosting)

<p align="center">
  <a href="docs/screenshots/dashboard.png"><img src="docs/screenshots/dashboard.png" width="244" alt="iPhone Compact dashboard, parked with 764 km of range and quick controls" /></a>
  &nbsp;&nbsp;
  <a href="docs/screenshots/android.png"><img src="docs/screenshots/android.png" width="239" alt="Android Compact dashboard, charging on AC at 71% with 552 km of range" /></a>
</p>

<p align="center"><em>Compact on iPhone and Android · Sample vehicles · <a href="docs/screenshots/README.md">View all three themes and the full gallery</a></em></p>

## Hosted beta

| Platform | Get the app | Updates |
| --- | --- | --- |
| iPhone · iOS 26+ | [Open the public invitation](https://testflight.apple.com/join/qzq5k8CU) on your iPhone. If you just installed TestFlight, open the link again and tap **Accept → Install**. | Open TestFlight → My Deepal → **Update**. |
| Android 10+ | [Latest signed APK](https://acefina.com/apps/my-deepal/android/apk) · [SHA-256](https://acefina.com/apps/my-deepal/android/checksum) | Open **Settings → Check for updates**. Android asks you to confirm installation. |
| Browser | [Open the dashboard](https://deepal.raiansar.workers.dev/). In Safari, use **Share → Add to Home Screen**. | Reload the page. |

**First visit?** Choose **Explore a sample car** to try the app without signing in or sending commands. Reopen **Settings → Quick tour** in either native app for a walkthrough. To [pair your car](docs/COMMUNITY.md#pair-your-car), link it in the official app first, then use the registered country, server and email or phone number. A new sign-in can end your earlier session, including in the official app.

**Updating?** Install over the existing app on the same phone to keep Energy history. Avoid uninstalling, clearing storage or choosing **Sign out and delete data**. [How Android transfers older logs](docs/COMMUNITY.md#app-updates)

> **Source for [Android beta 13](https://github.com/RaiAnsar/my-deepal/releases/tag/v1.0.0-beta.13), iPhone build 25 and the Worker** · [Browse the matching snapshot](https://github.com/RaiAnsar/my-deepal/tree/source-android-13-ios-25) or [download the source ZIP](https://github.com/RaiAnsar/my-deepal/archive/refs/tags/source-android-13-ios-25.zip). GitHub’s automatic archives on the original beta 13 release point to older code.

## Find your way around

Choose a theme in **Settings → Appearance** or use the palette on iPhone. Both apps offer **Original** and **Touring** app icons. iPhone also supports Dynamic Type, VoiceOver and light or dark appearance.

| Theme | Where to look |
| --- | --- |
| [Compact](docs/screenshots/dark.png) | The car sits over a mountain scene. Tap the tire icon for each wheel, expand the shortcut row for more actions, or open **Temperature**, **Energy** or the charging row. |
| [Milky](docs/screenshots/light.png) | A light dashboard with lavender accents puts vehicle status, range and charging together on the Car tab. |
| [Studio](docs/screenshots/studio.png) | A white and teal layout separates **Home**, **Controls**, **Energy** and **Health**. Open Health for diagnostics. |

The **S05 range extender in Pakistan** is the reference vehicle. Available readings and actions depend on the car, account, region and gateway. Other models and markets still need owner testing.

### Vehicle status and controls

- **Car** shows the last report time, lock state, openings, odometer, tire pressures, warnings and range. Battery-only mode hides the fuel display. Set **Powertrain** in iPhone Settings or Android **Energy → Rates and capacity** if automatic detection needs help.
- **Doors, windows and trunk** offer explicit open/close or lock/unlock actions where supported. The hosted native apps use your existing control PIN for setup and biometrics for each protected action. [How vehicle access works](docs/COMMUNITY.md#vehicle-access)
- **Find car, lights and horn** help locate the vehicle. **Climate** offers heat and cool presets, a target temperature, Start, Apply and Stop. Set a [one-time cabin timer](docs/COMMUNITY.md#one-time-cabin-timer) or use seat heating, ventilation and steering wheel heat on equipped cars. Cabin humidity and outdoor temperature appear when available.
- **Charging** shows battery level, AC or DC, current and estimated time remaining when reported. Preview the energy and cost of a target percentage. Supported cars can also accept a charge limit or a schedule. For immediate charge start/stop or current adjustment, use the car or the official app where available. [Charging guide](docs/COMMUNITY.md#charging-and-climate)

**Check the vehicle report time.** A successful refresh can return the same old reading. Treat an unknown lock state as unconfirmed. After sending a command, check a newer report or the car itself before repeating it. A request acknowledgement alone cannot confirm what changed. The [support report](docs/COMMUNITY.md#vehicle-support) helps distinguish delayed readings from failed requests.

<p align="center">
  <a href="docs/screenshots/controls.png"><img src="docs/screenshots/controls.png" width="190" alt="Studio climate controls on iPhone with a cabin timer" /></a>
  <a href="docs/screenshots/android-energy.png"><img src="docs/screenshots/android-energy.png" width="186" alt="Android Energy showing battery use and petrol cost for the same day" /></a>
  <a href="docs/screenshots/charging-management.png"><img src="docs/screenshots/charging-management.png" width="190" alt="iPhone charge target and estimate on a sample vehicle that supports limits" /></a>
</p>

## Energy and mileage

Compare **Drives**, **EV only** and **Charging** by day or week. Enter usable battery capacity, tank size where applicable, currency and prices in the iPhone Energy sliders or Android **Rates and capacity**. A blank price leaves that cost unknown. Zero means free.

- **Mixed drives** combine estimated net battery use at the standard electricity rate with estimated petrol use. In the [Android example](docs/screenshots/android-energy.png), 7 kWh cost PKR 350 and 1.25 L cost PKR 351, for an estimated **PKR 701**. Partial readings can leave costs unaccounted for.
- **Charging and refuelling** record purchases separately. Set AC, DC and petrol rates. Edit a single charge or possible refuel from its details, using **Review sessions** on Android. The averages weight each priced purchase by estimated kWh or litres. Adding purchases to driving costs would count the same energy twice.
- **History stays on the phone.** On iPhone, tap the odometer on Car to jump to the log. Tap a drive to review the readings or change its label. The choice stays with that car on this device.

<details>
<summary>How the app estimates EV use, charging type, refuels and missing distance</summary>

The apps use the reported AC/DC type first. With no type, a gain of at least two percentage points over at least five minutes averaging over 10 kW of stored power is **Likely DC**. Fast AC can also cross that threshold. Other unidentified visits use the standard rate. Conflicting types need a manual price. Previously priced purchases keep their rates when defaults change in the same currency. Changing currency does not convert amounts.

- **Drives** include unplugged power-on sessions. A stationary session can appear here. **EV only** includes drives you confirm and those labeled **Likely EV**. Open a drive to see the fuel gauge and choose **Automatic**, **EV only** or **Used fuel**. Your choice takes priority on this phone.
- **Likely EV** requires distance traveled, a net battery drop, steady fuel across fresh unplugged reports no more than ten minutes apart and no reported engine activity. A small amount of petrol use can escape detection. Long gaps and older history without fuel readings need manual confirmation.
- **Possible refuel** marks a rise of at least five percentage points. Several increases at the same stop or within 200 metres within ten minutes can count as one refill. The time shown is when the increase was detected. The estimated gauge drop plus possible refills is converted to litres using the configured tank capacity and to cost using the selected fuel price. A refill or charge entirely between reports may be missed.
- **Recovered drives** appear when the odometer advances between two valid reports outside a recorded drive, with no active charging at either reading. The app counts the distance once on the date of the later report. A battery drop gives a net estimate for that interval, which may include several trips or parked use. If the battery gauge stays level or rises, battery use is unknown. Fresh fuel readings can still provide a petrol estimate when the car was unplugged at both ends and the fuel gauge did not rise. Check the readings in the drive details and mark **EV only** if the engine stayed off throughout. If new reports replace a gap, check the new entries before marking them.
- **Charging** groups readings while plugged in. A pause during a visit stays with that charge. The net battery increase and the net decrease on drives are separate views of energy and are never added together.
- A ten-point drop on a 20 kWh usable pack gives an estimated 2 kWh. Multiplying by the selected price gives the estimated electricity cost. Drive totals sum each visit’s net battery drop after observed battery gains and add the estimated petrol cost. Battery energy carried between visits can affect the estimate. Observed battery drops and gains show sampled battery activity, which may include engine charging and regeneration. Costs are approximate and exclude charging losses and fees. Percentage changes can miss small trips, especially between polls. Day boundaries use the phone’s calendar. Observed changes across midnight are apportioned by time. Visit details show the full session.
- The iPhone merges up to 400 recent history entries per refresh and keeps up to 180 days locally per service URL, including across app token changes. Long gaps during activity split the log. Partial visits show observed readings only. Period mileage starts with the first available reading and needs two readings. On older Workers only phone observations provide mileage. The Worker saves odometer, fresh fuel percentage, vehicle report time and engine status when available. During powered, unplugged sessions it keeps fuel and engine changes and samples steady fuel at the first regular poll after five minutes. These extra readings can shorten the time covered by 400 entries. Neither fetching history nor changing the price wakes the vehicle.

</details>

## Widgets, alerts and diagnostics

| | iPhone | Android |
| --- | --- | --- |
| At a glance | Home Screen and Lock Screen widgets, also available on Mac through Continuity | Home screen widget with optional background checks |
| While charging | Live Activity on the Lock Screen and, on supported phones, Dynamic Island | Quiet charging notification and a Live Update chip on eligible Android 16 devices |
| Alerts | Apple push notifications | Opt-in background alerts and update notifications |
| Shortcuts | Siri can check charge and lock status, find the car and request heating or cooling | Expand the dashboard shortcut row for lights, horn and Find car |

Recent alerts cover charging starts, completions and interruptions, a car left open or unlocked, low battery or fuel, tire pressure, warning lights, key-fob battery and cabin readiness when reported. Background checks read saved reports and leave the car asleep. Refresh timing depends on the phone and the vehicle’s last report. [Widget setup](docs/COMMUNITY.md#app-icon-and-charging-updates)

**Read-only Bluetooth diagnostics** use a compatible ELM327 Bluetooth LE adapter. Open **Diagnostics** or **Health** in Studio for available battery readings and fault codes. The app never clears codes. [See the sample scan](docs/screenshots/diagnostics.png)

<details>
<summary>iPhone readings, adapters and experimental S05 pack data</summary>

The iPhone also shows 12 V readings, range extender data and trip estimates when available. Set the battery size in Energy to estimate remaining kWh. Saved readings show their capture time. Polling stops after three minutes parked.

Choose **Scan S05 battery** while connected, powered and stationary for a single read. The experimental [community profile](https://github.com/iternio/ev-obd-pids/tree/1cb4f34b1d50208d99de5a0d019667a5340f9f25/deepal/s05) can show pack voltage, current, power, temperature range and cell voltage extremes. Pack health remains unverified and individual cell health is unavailable. Some variants return only standard readings. Forgetting the adapter clears the saved charge and pack scan.

The command list covers adapter setup, service 01, three fault-code reads and eight fixed service 22 battery reads. The standard FFF0 adapter has been tested on an S05 REEV. The additional [vLinker BLE interface](https://buildforpeople.dev/docs/opencarmind/hardware/adapters.html) still needs hardware testing.

</details>

## Architecture

The native apps and web dashboard use a Cloudflare Worker. A Durable Object manages each hosted account’s Changan session, reads reports over REST and MQTT, runs alert rules and relays approved commands. It can push iPhone alerts and charging updates through APNs. Energy history, personal prices and Bluetooth readings stay on the user’s device. See [privacy and sign-out](docs/COMMUNITY.md#privacy-and-sign-out).

### Why a Cloudflare Durable Object?

Changan allows one active session per account. The Worker can refresh that session and serve the same saved report to the app, widgets and shortcuts without each client signing in separately. A new hosted login replaces the previous one.

## Repository Layout

```
.
├── android/                # Native Java app, widgets, migration, tests and APK build script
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
├── obd/                    # `elm.swift`: read-only command-line helper for the OBD dongle (macOS, Bluetooth LE)
├── adb/                    # Read-only head-unit summaries and offline tests
└── DESIGN.md               # iOS design system tokens & asset provenance
```

## Quick Start (Self-Hosting)

The private Worker supports the browser dashboard and an iPhone Debug build. The [native Android client](docs/COMMUNITY.md#building-the-android-client) connects to the hosted Worker.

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

Edit `service/wrangler.jsonc` with your vehicle's sales `COUNTRY` code (e.g. `NO`, `AU`, `TH`, `PK`, `GB`) and gateway `ENVIRONMENT` (`release_eu`, `release_ase`, etc.), then set your app bearer token and deploy.

```bash
# Generate a strong random token and save it as a Worker secret
openssl rand -hex 32
npx wrangler secret put APP_TOKEN

# Deploy to Cloudflare Workers
npx wrangler deploy
```

Open your Worker URL in a browser for the private dashboard. Keep the Worker address and access token private. Update an existing Worker before updating the phone app so the phone can verify climate changes.

#### Optional push notifications and charging Live Activities

Create an APNs `.p8` key in the Apple Developer portal, then store the four APNs secrets on your Worker.

```bash
npx wrangler secret put APNS_KEY < AuthKey_XXXXXXXXXX.p8
npx wrangler secret put APNS_KEY_ID      # 10-character Key ID
npx wrangler secret put APNS_TEAM_ID     # 10-character Apple Team ID
npx wrangler secret put APNS_TOPIC       # Your bundle ID, e.g. com.yourname.mydeepal
```

For separate development and production keys, use the production topic key above and add `APNS_SANDBOX_KEY` and `APNS_SANDBOX_KEY_ID` for development. TestFlight uses production.

### 2. Build the iOS App (`ios/`)

```bash
cd ios  # From the repository root
cp Config/Secrets.example.xcconfig Config/Secrets.xcconfig
```

Fill in `ios/Config/Secrets.xcconfig`. Git ignores this file.

```xcconfig
BUNDLE_ID_PREFIX = com.yourname
DEVELOPMENT_TEAM = ABCDE12345
SERVICE_URL = https:/$()/my-deepal.your-subdomain.workers.dev
APP_TOKEN = paste-the-app-token-here
```

Generate the Xcode project and open it in Xcode.

```bash
xcodegen generate
open MyDeepal.xcodeproj
```

Select your iPhone as the destination in Xcode and run the **Debug** configuration (`⌘R`). The **Release** configuration uses `Config/Distribution.xcconfig` for the public hosted beta and ignores private overrides and build tokens.

> **Offline preview** — In Xcode, edit the `MyDeepal` scheme and add `-fixture` to *Arguments Passed On Launch* to run the full UI offline with sample vehicle data. Try `-fixtureVariant parked`, `-fixtureVariant alarm`, `-fixtureVariant stale`.

### 3. Sign In Once

Open **My Deepal** in the private iPhone build. Choose the server and country for your account, enter your registered email address or phone number, then confirm the latest code. Signing in may end another Changan session. If supported, use a separate account with shared vehicle access.

On a private installation, save your 6-digit remote-control PIN under **Settings → Control PIN**. The private service verifies it and keeps it in your Durable Object. The hosted app uses a different [vehicle access flow](docs/COMMUNITY.md#vehicle-access).

For the offline demo, launch with `-fixture -fixtureTab energy`. Add `-fixtureCharges`, `-fixtureEV`, `-fixtureDay`, `-fixtureRate`, `-fixtureVariant recovered` or `-fixtureVariant fuel` to inspect a particular state. Prices, capacities and drives in fixtures are examples.

## Read-only Android head-unit summary

With the vehicle parked and an already authorized ADB connection, run `python3 adb/snapshot.py`. If multiple devices are attached, select the head unit with `ADB_SERIAL=<serial>`. You can supply its known IPv4 address and port as a positional argument. Each read has a 12-second timeout. No device settings are changed.

Each run creates a private folder in `dumps/` with `SUMMARY.txt` and `snapshot.json`. Use `python3 adb/snapshot.py --compare dumps/<previous>/snapshot.json` to see changes to Android version, build, display, available memory and storage. A partial report exits with code 2. The summary omits device serials, addresses, app lists, raw logs, settings and screenshots.

## Publishing a beta

See the [beta release guide](docs/RELEASING.md) for the pre-push privacy checks, Android releases, iOS archives and matching source tags.

## Running Tests

```bash
# From the repository root, all offline
(cd service && npm test)
(cd ios/Packages/DeepalKit && swift test)
python3 -m unittest discover -s adb
```

## Security Notes

- **Never commit** `ios/Config/Secrets.xcconfig`, `service/wrangler.jsonc` (if it contains your account ID), `.p8` push keys, or session files. All of these are listed in `.gitignore`.
- The static dashboard and `GET /v1/health` are public. Protected private `/v1` requests require `Authorization: Bearer <APP_TOKEN>` verified with constant-time SHA-256 comparison (`crypto.subtle.timingSafeEqual`).
- A native build made with your personal service URL and app token contains both values. Keep it private. Distribute only builds with those settings blank.
- Private deployments can store Changan credentials and the control PIN in your own Durable Object. Never put them in a mobile build. For community controls, follow the [setup and privacy guide](docs/COMMUNITY.md#vehicle-access).

## Disclaimer & Credits

**My Deepal** is an independent, unofficial open-source project. It is not made, endorsed, or supported by Deepal or Changan. Use at your own risk.

- The Changan/Deepal REST & MQTT protocol implementation (`service/src/deepal/`) and the overhead S05 vehicle graphic (`CarTop`) are derived from [homey-deepal](https://github.com/hrkvalvik/homey-deepal) by **hrkvalvik**, built on [ha-deepal-alternative](https://github.com/Sunek0/ha-deepal-alternative) by **Sunek0** and contributors — both under the MIT License.
- The layered S05 side view in `Assets.xcassets/S05` comes from [ha-deepal-alternative](https://github.com/Sunek0/ha-deepal-alternative) under the MIT License. See [the bundled notice](ios/MyDeepal/Resources/S05-LICENSE.txt). The [S05 Companion](https://github.com/rmxs/deepal-S05-Companion) inspired the dashboard layout and energy views.
- Generic fault code descriptions (`ios/MyDeepal/Resources/TroubleCodes.json`) come from [dtc-database](https://github.com/Wal33D/dtc-database) by **Wal33D**, under the MIT License (notice in `TroubleCodes-LICENSE.txt`).

## License

[MIT](LICENSE) © 2026 Rai Ansar
