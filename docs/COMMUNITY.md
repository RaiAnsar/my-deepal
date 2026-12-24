# My Deepal community beta

[Download My Deepal or open the web app](https://acefina.com/apps/my-deepal). You can explore a sample car without a Changan account. To connect a live car, use the hosted sign-in with one linked vehicle. No server setup is required.

My Deepal is an independent project. The S05 REEV in Pakistan is the reference vehicle. Other models, including the S07, and gateways outside Pakistan still need owner testing.

| Client | Access | Included |
| --- | --- | --- |
| Android 10 and later | Install the signed MyDeepal.apk from [Releases](https://github.com/RaiAnsar/my-deepal/releases) after checking its SHA256SUMS | Regional sign-in, dashboard, Energy, charging controls, Bluetooth diagnostics, widget and optional background checks |
| iPhone web app | [Open in Safari](https://deepal.raiansar.workers.dev/), then Share → Add to Home Screen → Open as Web App → Add | Dashboard, Energy and supported controls. No native scanner, widget or alerts. |
| Native iPhone, iOS 26 and later | Check [Acefina](https://acefina.com/apps/my-deepal) for TestFlight availability | Energy history, Siri, widgets, optional Apple notifications, charging Live Activities and Bluetooth diagnostics |

## App updates

Android beta 5 and later check for newer signed APK releases on startup and offer **Download & install** when an update is available. **Check for app updates** is available before sign-in. Tap **Enable alerts** there to allow background update notifications. Android schedules a network check approximately every six hours and may defer it. The first update may require allowing installations from My Deepal in Android settings. Every install still needs Android's confirmation. Older versions need one manual update from Releases.

On iPhone, [TestFlight](https://testflight.apple.com/join/qzq5k8CU) handles updates and can notify and automatically update testers when a new build is available. Open My Deepal's TestFlight page to enable automatic updates. The next native beta also links to TestFlight from sign-in and Settings.

## App icon and charging updates

Choose **Settings → Appearance → App icon** on iPhone or **Change app icon** beside the update check on Android. Choose **Touring** for the car illustration or **Original** to switch back.

The native iPhone battery widget requests a saved report about every 15 minutes while charging and every 30 minutes otherwise. iOS schedules the actual refresh. The charging Live Activity uses Apple push updates independently. Both use the vehicle report time and mark old readings after 30 minutes. Background reads use the saved state endpoint and leave the car asleep.

<p align="center">
  <img src="screenshots/android.png" alt="Android sample dashboard" width="220" />
  <img src="screenshots/region.png" alt="iPhone gateway and sales country selection" width="220" />
  <img src="screenshots/charging-management.png" alt="Charging with a sample car that supports a charge limit and schedule" width="220" />
</p>

These previews use sample data. Check your vehicle’s own feature list before relying on a control.

## Pair your car

1. Register and link one vehicle in the official Changan app first. A new sign-in can end the official app session. Use a separate shared vehicle account where supported.
2. Select the account region and the country where you registered. For Colombia choose **Colombia (CO)** and **Latin America**. For Pakistan choose **Pakistan (PK)** and **Asia · Singapore**. Use only the newest code requested in My Deepal. After a network or rate-limit error wait a minute before trying again. Never share a code or PIN. Other gateways are **Asia · Changan Connect**, **Europe** and **Latin America**.
3. Read the connection permission, choose Email or Phone and enter the email address or mobile number linked to your car account. For Pakistan, enter the local number starting with 03 or use +92 followed by the number without the leading zero. Confirm the newest code sent by email or SMS. Availability depends on your Changan account and gateway. Never post a sign-in code or car PIN. Sign-in never requires a vehicle control PIN.
4. Check your vehicle name and report time. Web refresh reads the saved report. Native iOS has a separate wake action. The sample car sends no commands.
5. Only the most recent sign-in stays active. Switching devices revokes the previous session. On the same iPhone, re-authenticating the same account and car restores its saved local logs.

### Sign-in support

If My Deepal shows a reference beginning with **MD-**, send only that reference privately to support within 48 hours. Keep your one-time code, PIN, phone number, email and screenshots private. A rejection can have several causes. Keep the country and gateway for your registered account.

When sign-in diagnostics are enabled, the Worker saves a separate record for each failed Changan step. It includes the UTC minute, selected country and effective gateway, sign-in step, error category, HTTP status and recognized Changan error code when available. It excludes email, phone number, IP address, one-time code, PIN, session and vehicle identifiers, and raw messages or response bodies. These records have no account link. Each expires after 48 hours, independently of sign-out. Local validation failures and expired challenges have no support record.

For the hosted operator, `LOGIN_DIAGNOSTICS` defaults to `off`. With this flag and `HOSTED_BETA` set to `on`, run `node service/lookup-signin.mjs MD-XXXX-XXXX-XXXX` with the actual reference. This uses the private operator token in `service/.prod-token`. There is no public lookup or search by email. Switching diagnostics off stops collection and lookup. Scheduled deletion still runs.

### Usage analytics

When enabled, the hosted Worker counts distinct verified accounts using the app and distinct login addresses (email or phone) that reach a Changan sign-in step, grouped by the native iOS app, Android app and web browser. It also counts code requests, sign-in successes and failures by step and error category. Counts use keyed pseudonyms and daily aggregates retained for 90 UTC calendar days, independently of sign-out. The analytics store excludes raw email addresses, phone numbers, IP addresses, credentials, vehicle identifiers, and provider messages. An address is attributed to a verification attempt only when the submitted challenge matches the stored challenge. Local validation, per-address cooldowns, and malformed, unknown or already deleted challenges may have no attributable identity. Requests rejected by the IP rate limiter are excluded from these aggregates and remain visible as HTTP 429 responses in Cloudflare request statistics.

For the operator, `LOGIN_ANALYTICS` defaults to `off`. Add the Analytics Durable Object binding and v2 migration from the example Worker configuration and provision a separate stable `ANALYTICS_KEY` secret before turning the flag on. Run `node service/analytics.mjs 7` for the past seven UTC calendar days, including today (also supports 1, 30 and 90). The CLI reads the HTTPS Worker origin and private operator bearer from the local `service/.prod-url` and `service/.prod-token` files. The report is restricted to that bearer. The totals cover activity after collection starts, include cached-report requests from background widgets, and count accounts or submitted email addresses or phone numbers rather than devices or installations. An unverified contact is a submitted address or number and the platform is client-reported. The combined platform count deduplicates across platforms and dates. Failure-only counts mean no successful sign-in was observed for that contact on the selected platform and during the reported period. If a request cannot be attributed, its failure is still counted separately. The report excludes any analytics writes that fail; those emit a fixed operational warning without sensitive data. Switching analytics off stops collection and report access.

## Vehicle access

On supported cars, iOS build 12 and Android beta 4 can show **Lock / Unlock**, **Windows** and **Trunk** when the hosted service enables them. Check the direction and make sure the doors, windows and trunk are clear before approving.

- On first use, enter your existing six-digit Changan control PIN in the native app. Create or reset this PIN in the official Changan app. It is separate from the email or SMS sign-in code.
- To verify without moving anything, choose **Settings → Vehicle access** on iPhone or **Set up vehicle controls** below the alerts on Android.
- Each action needs Face ID or Touch ID on iPhone or a strong biometric such as a fingerprint on Android. If biometrics are unavailable, use the official app. Web browsers and voice shortcuts cannot authorize these commands.
- Your phone encrypts the PIN for Changan. My Deepal does not save the PIN. It stores an encrypted control authorization bound to the current sign-in, vehicle and device key for up to seven days. A new sign-in or device key requires verification again. Signing out deletes the hosted authorization.
- Each approval is valid for one action for two minutes. If approval times out after submission, check the car before trying again.

For operators, `HOSTED_CONTROLS` defaults to `off`. Set it to `on` only for an approved rollout. Setting it back to `off` hides the controls and blocks challenge and confirmation requests on the hosted service. The service checks the signature and the Changan authorization. It relies on the native apps to require biometric keys and does not attest the device.

## Privacy and sign-out

See [privacy and support](https://acefina.com/apps/my-deepal#privacy). Acefina runs the shared service on Cloudflare. It processes the email address or phone number and one-time code for sign-in with Changan, retains the session, linked car details, reports, events, settings and notification registrations, and relays requested commands. An uncompleted code request expires in ten minutes. Each sign-in lasts up to 30 days. Sign out to remove hosted data sooner. This leaves the official Changan account in place.

Android and Safari use a secure, HTTP-only session cookie. The local energy log, EV decisions and tariff return when the same account and car sign back in on this device. Signing out, deleting earlier data on the sign-in screen or connecting another car removes the previous log. Other devices cannot recover local decisions. On Android, choose **Car → Recent alerts → Widget & background alerts** and enable updates before adding the widget. Android schedules checks of saved reports every 15 minutes or longer and may defer them. Enable notifications for new alerts and a quiet charging progress notification. Supported Android 16 phones may also show a Live Update chip. Charging notifications expire 30 minutes after the last vehicle report. Sign-in changes turn off background access.

In **Energy**, compare days and weeks, enter your battery capacity and tariff, and review recovered drives. "Likely EV" needs consistent fuel readings and a falling battery. Tap a drive to mark **EV only** or **Fuel used**. Net charge changes can miss intervening stops, fuel use or charging. No measurement means an unknown cost. The Android diagnostics screen reads available values once while open. Some adapters or vehicles provide no usable S05 pack reply. Cell extrema and the experimental health field cannot establish individual cell health.

Native iOS uses the device Keychain and can receive Apple push notifications. **Settings → Sign out and delete data** also clears that car’s local energy and diagnostic history on this iPhone. A revoked or expired session hides local logs until the same owner and car sign back in. Use **Delete earlier data on this iPhone** at sign-in to clear local records from previous sessions without signing back in. No Bluetooth data or electricity tariff is sent to the service.

## Private installations

The hosted APK replaces the private Worker setup in beta 1. Self-hosters can continue using their own Worker in a browser or a private iOS Debug build. See [self-hosting](../README.md#quick-start-self-hosting). For browser access on older deployments, copy the `assets` setting from `service/wrangler.example.jsonc` into your local `wrangler.jsonc` and redeploy. Keep the original Worker name and Durable Object binding when updating. The private API stays at `/v1`. Leave `HOSTED_BETA` off on private installations. The public operator uses `/community/v1` on the existing Worker with both `LOGIN_LIMIT` and `APP_LIMIT` bindings and `HOSTED_BETA` set to `on`.

## Charging and climate

Open **Energy → Charging**. Native iOS also offers **Settings → Charging**. The limit displayed as reported comes from the car. Selecting a percentage only prepares a request. Hosted clients offer a charge limit only when the car advertises support. Private native builds keep an experimental option behind a separate disclosure and confirmation.

Scheduled charging requires a reported plan list and advertised support. A blank end time means until full. The phone’s current GMT offset must match the vehicle. A window can span midnight. Remove the existing plan before creating a replacement. Removing a plan can start charging immediately. Multiple active plans or duplicate active identifiers require checking the car directly.

On the native iPhone dashboard, Heat, Cool and the temperature stepper select a target. Tap **Start** or **Apply** to send it. **Stop** always requests climate off, including when the last reading says Off. A second request can take time if the first is still running. Check the next report for climate and vehicle power separately. Stopping climate does not issue a vehicle shutdown command.

A request can be accepted before the car changes. Confirm the next reading and the vehicle display, especially for the first schedule or limit. If climate refuses to stop, check the car directly and report only the error text or numeric result code. Never share private account details.

### One-time cabin timer

On versions with **Climate → Set timer**, choose a start in the next 24 hours, a temperature and a duration of 5–60 minutes. Check the displayed time zone and confirm **Schedule once**. The Worker saves one timer per car and can send the start while the app is closed. Only schedule for an empty car parked outdoors, locked and powered off. A start time is when the request is due. It does not guarantee a cabin temperature by that time.

**Cancel timer** removes an unsent start. **Stop** also cancels a pending start, then requests climate off. Signing in again or signing out of the hosted service clears the timer. If the timer has already fired, check climate and use **Stop** as needed.

At the chosen time the Worker checks the latest cloud report. A sleeping car’s reading can be up to 24 hours old. Missing evidence of a locked, closed, powered-off car with climate off, an expired session, or delays over two minutes can skip the start. **Start requested** means the command was acknowledged. Check the car’s next climate report to confirm. An unconfirmed request is never retried automatically.

## Building the Android client

Install JDK 21, Android platform 37.0 and build tools 36.1.0. Set `ANDROID_HOME` if the SDK is outside the standard macOS location. Set `DEEPAL_KEYS` to a private directory outside the checkout containing a signing keystore named `release.jks` with alias `deepal` and the matching password in a permissions-restricted file called `password`. Use the same key for updates. Run `./android/build.sh`. The APK and SHA256SUMS are written to `android/build/`.

The Android package bundles the dashboard assets and uses Android System WebView. The hosted service address is fixed. Use a current WebView. Back closes an open dialog or exits the app. To roll back a Worker update, use `npx wrangler rollback <previous-version-id>` in the service directory. A rollback does not reverse a command already sent to the car.

To publish an Android update for beta 5 and later, increase the Android version code, sign with the same release key, and publish the `MyDeepal.apk` and `SHA256SUMS` assets in a GitHub release tagged `v1.0.0-beta.N`, where `N` equals the Android version code. The updater requires the release asset's SHA-256 digest, verifies the downloaded file, package name, version and signing certificate, and opens the Android installer. Drafts and older builds are ignored.
