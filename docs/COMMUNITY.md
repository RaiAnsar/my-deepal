# My Deepal community beta

[Get My Deepal](https://acefina.com/apps/my-deepal) · [Screenshot gallery](screenshots/README.md) · [Feature overview](../README.md#find-your-way-around) · [Privacy and sign-out](#privacy-and-sign-out)

Choose **Explore a sample car** to browse without an account. For a live car, the hosted apps use one linked vehicle per account. No server setup is required. The reference vehicle is an S05 range extender in Pakistan. Other models, including the S07, and gateways outside Pakistan still need owner testing.

| Platform | Install |
| --- | --- |
| iPhone · iOS 26+ | Open [the public TestFlight link](https://testflight.apple.com/join/qzq5k8CU) on your iPhone. If prompted, install TestFlight and reopen this same link. Choose **Accept → Install**. If you see **Redeem Code**, cancel that prompt and return to the link. |
| Android 10+ | Download [MyDeepal.apk](https://acefina.com/apps/my-deepal/android/apk) and check its [SHA-256 checksum](https://acefina.com/apps/my-deepal/android/checksum). Confirm the installation in Android. [Release notes](https://github.com/RaiAnsar/my-deepal/releases/tag/v1.0.0-beta.13) |
| Web | [Open the dashboard](https://deepal.raiansar.workers.dev/). In Safari choose **Share → Add to Home Screen → Open as Web App → Add**. The browser includes Energy and a subset of controls. Use a native app for widgets, protected access and Bluetooth diagnostics. |

## App updates

**Keep the existing app and its storage.** Energy history is local to your device. Install the update over the current app. Avoid deleting data, uninstalling or signing out during the update.

- **Android** checks for updates on launch. Open **Settings → Check for updates** for a manual check or to enable optional update alerts. Starting with beta 5, the updater verifies the APK and asks Android to install it. The first update may require allowing installations from My Deepal. For an older build, use the APK link above.
- **Upgrading from the Android WebView app** to beta 10 or later transfers the current session, saved readings, drive labels, rates and theme on first launch. Keep the app installed and tap **Retry** if the transfer pauses. An expired session needs a fresh sign-in with the same account and car. The transfer reads the old app’s offline storage using Android System WebView and checks the native copy. The current app uses native screens and a Java HTTPS client for normal use.
- **iPhone** uses [TestFlight](https://testflight.apple.com/join/qzq5k8CU). Open My Deepal there to update or turn on automatic updates. My Deepal Settings also links to TestFlight.

## App icon and charging updates

Use **Settings → Appearance** to switch between **Compact**, **Milky** and **Studio**, or choose **App icon → Touring** for the car icon. Choose **Original** to switch back. iPhone also offers **Match iPhone**, **Light** and **Dark** appearance options.

- **iPhone** can show a battery widget and a charging Live Activity. The widget requests a saved report about every 15 minutes while charging and every 30 minutes otherwise. iOS schedules the actual refresh. The Live Activity can receive push updates independently. Both use the vehicle report time.
- **Android** has **Settings → Widget and background alerts**. Enable updates before adding the widget. Android schedules checks every 15 minutes or longer and can defer them. Enable notifications for alerts and a quiet charging progress notification. Supported Android 16 phones can also show a Live Update chip. Charging notifications expire 30 minutes after the last vehicle report. Check background access again after a sign-in change.

<p align="center">
  <a href="screenshots/region.png"><img src="screenshots/region.png" alt="Android email or phone sign-in with country and server choices" width="204" /></a>
  <a href="screenshots/guide.png"><img src="screenshots/guide.png" alt="Quick tour on iPhone with links to four features" width="209" /></a>
  <a href="screenshots/android-shortcuts.png"><img src="screenshots/android-shortcuts.png" alt="Android Compact with both rows of shortcuts open" width="204" /></a>
</p>

## Pair your car

1. Register and link one vehicle in the official Changan app first. A new sign-in can end the official app session. Use a separate shared vehicle account where supported.
2. Choose **Email** or **Phone**, enter the address or number linked to your car and select the country where the account was registered. For Pakistan choose **Pakistan (PK)** and **Asia · Singapore**. Use a local number starting with **03** or **+92** followed by the number without the leading zero. For Colombia choose **Colombia (CO)** and **Latin America**. Other gateway choices include **Asia · Changan Connect** and **Europe**.
3. Read the connection permission and request a code. Enter the newest code requested in My Deepal for that email address or phone. After a network or rate-limit error, wait before trying again. Never share the code or your car PIN. Sign-in only needs the one-time code.
4. Check the vehicle name and report time. Use **Settings → Quick tour** to find controls, charging, Energy and diagnostics. In Studio, look for **Health**.
5. Only the latest sign-in stays active. Switching devices can revoke the earlier session. Signing back into the same account and vehicle on the same device can restore access to retained local logs.

### Sign-in support

If My Deepal shows a reference beginning with **MD-**, send only that reference privately to support within 48 hours. Keep your one-time code, PIN, phone number, email and screenshots private. A rejection can have several causes. Keep the country and gateway for your registered account.

When sign-in diagnostics are enabled, the Worker saves a separate record for each failed Changan step. It includes the UTC minute, selected country and effective gateway, sign-in step, error category, HTTP status and recognized Changan error code when available. It excludes email, phone number, IP address, one-time code, PIN, session and vehicle identifiers, and raw messages or response bodies. These records have no account link. Each expires after 48 hours, independently of sign-out. Local validation failures and expired challenges have no support record.

### Vehicle support

When a report is stuck, open **Settings → Account → Support report** on iPhone, **Settings → Support report** on Android or **Diagnostics → Support report** on the web. Share the text privately with support. The times and ages apply to the saved snapshot. Opening the report uses the existing dashboard data and sends no commands.

The hosted service keeps the last three check outcomes in the existing account data. Live and cloud timestamps each compare with the saved vehicle report before that check. A repeated timestamp can explain an unchanged display even when a check succeeded. The support report can also show the last four remote control outcomes from the past day, with UTC times, control names and the step that failed. For two minutes after an access request, the report shows whether a newer access reading arrived. A new sign-in clears these outcomes. The latest climate result describes the request. An acknowledgement alone cannot confirm the current cabin state. Signing out clears these records. The report contains UTC times, elapsed minutes, fixed outcome labels and client platform/build. Sharing is optional. It excludes contact details, credentials, vehicle identifiers, sensor values and provider messages.

### Usage analytics

When enabled, the hosted Worker counts distinct verified accounts using the app and distinct login addresses (email or phone) that reach a Changan sign-in step, grouped by the native iOS app, Android app and web browser. It also counts code requests, sign-in successes and failures by step and error category. Counts use keyed pseudonyms and daily aggregates retained for 90 UTC calendar days, independently of sign-out. The analytics store excludes raw email addresses, phone numbers, IP addresses, credentials, vehicle identifiers, and provider messages. An address is attributed to a verification attempt only when the submitted challenge matches the stored challenge. Local validation, per-address cooldowns, and malformed, unknown or already deleted challenges may have no attributable identity. Requests rejected by the IP rate limiter are excluded from these aggregates and remain visible as HTTP 429 responses in Cloudflare request statistics.

Counts can include background widget reads. A person using both an email address and a phone number can appear under both sign-in methods. The platform is reported by the client.

The operator can review report freshness over a selected period or the past hour. Each view counts the latest dashboard or widget response per verified account. A report is stale at 15 minutes of vehicle age, even when the Worker just checked. Missing or future timestamps count as unknown. The date-range report also counts accounts that ever saw stale data and those whose latest response was fresh after a stale one. Poll reasons describe observed results. A repeated timestamp alone cannot establish whether the vehicle slept or the service was delayed.

The Worker keeps one entry per account pseudonym per UTC day for 90 days with the latest observation time, age band, check category and whether any response was stale. Collection uses existing state reads and excludes vehicle readings, lock values and raw errors. The dashboard treats a lock reading as unknown when its own timestamp is missing, in the future or at least 15 minutes old.

## Vehicle access

On supported cars, the native iPhone and Android apps can show **Lock / Unlock**, **Windows** and **Trunk** when the hosted service enables them. Check the direction and make sure the doors, windows and trunk are clear before approving.

- On first use, enter your existing six-digit Changan control PIN in the native app. Create or reset this PIN in the official Changan app. It is separate from the email or SMS sign-in code.
- To verify without moving anything, choose **Settings → Vehicle access** on iPhone or **Settings → Set up vehicle controls** on Android.
- Each action needs Face ID or Touch ID on iPhone or a strong biometric such as a fingerprint on Android. If biometrics are unavailable, use the official app. Web browsers and voice shortcuts cannot authorize these commands.
- Your phone encrypts the PIN for Changan. My Deepal does not save the PIN. It stores an encrypted control authorization bound to the current sign-in, vehicle and device key for up to seven days. A new sign-in or device key requires verification again. Signing out deletes the hosted authorization.
- Each approval is valid for one action for two minutes. If approval times out after submission, check the car before trying again.
- If Changan declines a saved authorization, the same control asks for your PIN again. Check the action, enter your existing PIN and approve with biometrics. Cancelling sends no further request to the car. A signing failure asks you to sign in again. The support report distinguishes these failures from PIN verification and result checks.

## Privacy and sign-out

See [privacy and support](https://acefina.com/apps/my-deepal#privacy). Acefina runs the shared service on Cloudflare. It processes the email address or phone number and one-time code for sign-in with Changan, retains the session, linked car details, reports, events, settings and notification registrations, and relays requested commands. An uncompleted code request expires in ten minutes. Each sign-in lasts up to 30 days. Sign out to remove hosted data sooner. This leaves the official Changan account in place.

Android protects the session with Android Keystore. The browser uses a secure HTTP-only cookie. Energy readings, drive decisions and prices are saved locally. Signing out and deleting data, clearing app storage or deleting earlier records removes local history. Other devices cannot recover it. See [Energy and mileage](../README.md#energy-and-mileage) for the difference between measured readings and estimates.

Native iOS uses the device Keychain and can receive Apple push notifications. **Settings → Sign out and delete data** also clears that car’s local energy and diagnostic history on this iPhone. A revoked or expired session hides local logs until the same owner and car sign back in. Use **Delete earlier data on this iPhone** at sign-in to clear local records from previous sessions without signing back in. No Bluetooth data or electricity tariff is sent to the service.

## Private installations

Self-hosters can continue using their own Worker in a browser or a private iOS Debug build. See [self-hosting](../README.md#quick-start-self-hosting). For browser access on older deployments, copy the `assets` setting from `service/wrangler.example.jsonc` into your local `wrangler.jsonc` and redeploy. Keep the original Worker name and Durable Object binding when updating. The private API stays at `/v1`. Leave `HOSTED_BETA` off on private installations. The public operator uses `/community/v1` on the existing Worker with both `LOGIN_LIMIT` and `APP_LIMIT` bindings and `HOSTED_BETA` set to `on`.

## Charging and climate

Open the charging row on the Compact dashboard or **Energy → Charging**. iPhone also offers **Settings → Charging**. The target slider estimates stored energy and its cost before charging losses. An estimate alone cannot stop a charge. Charging current is read-only. Use the car or official app for immediate charge start or stop where supported. The limit displayed as reported comes from the car. Selecting a percentage only prepares a request. Hosted clients offer a charge limit only when the car advertises support. Private native builds keep an experimental option behind a separate disclosure and confirmation.

Scheduled charging requires a reported plan list and advertised support. A blank end time means until full. The phone’s current GMT offset must match the vehicle. A window can span midnight. Remove the existing plan before creating a replacement. Removing a plan can start charging immediately. Multiple active plans or duplicate active identifiers require checking the car directly.

In **Climate**, the Heat and Cool presets and temperature control select a target. Tap **Start** or **Apply** to send it. **Stop** always requests climate off, including when the last reading says Off. A second request can take time if the first is still running. Check the next report for climate and vehicle power separately. Stopping climate does not issue a vehicle shutdown command.

A request can be accepted before the car changes. Confirm the next reading and the vehicle display, especially for the first schedule or limit. If climate refuses to stop, check the car directly and report only the error text or numeric result code. Never share private account details.

### One-time cabin timer

In **Climate**, tap **Set timer** and choose a start in the next 24 hours, a temperature and a duration of 5–60 minutes. Check the displayed time zone and confirm **Schedule once**. The Worker saves one timer per car and can send the start while the app is closed. Only schedule for an empty car parked outdoors, locked and powered off. A start time is when the request is due. It does not guarantee a cabin temperature by that time.

**Cancel timer** removes an unsent start. **Stop** also cancels a pending start, then requests climate off. Signing in again or signing out of the hosted service clears the timer. If the timer has already fired, check climate and use **Stop** as needed.

At the chosen time the Worker checks the latest cloud report. A sleeping car’s reading can be up to 24 hours old. Missing evidence of a locked, closed, powered-off car with climate off, an expired session, or delays over two minutes can skip the start. **Start requested** means the command was acknowledged. Check the car’s next climate report to confirm. An unconfirmed request is never retried automatically.

## Building the Android client

The Android app uses native Java screens and an HTTPS client for the hosted Worker. Android System WebView only runs during the one-time transfer from older installations. If you already use the [signed release](https://acefina.com/apps/my-deepal/android/apk), keep updating with that release to preserve your local history. Test builds signed with your own key on a separate device or emulator.

Install JDK 21, Android platform 37.0 and build tools 36.1.0. Set `ANDROID_HOME` if the SDK is outside the standard macOS location. Set `DEEPAL_KEYS` to a private directory outside the checkout containing a signing keystore named `release.jks` with alias `deepal` and the matching password in a permissions-restricted file called `password`. Use the same key for updates. Run `./android/build.sh`. The APK and SHA256SUMS are written to `android/build/`.

For a public update, use the [beta release command](RELEASING.md). It builds the signed APK and checksum from the scanned source and creates the matching GitHub tag before uploading either file.

To roll back a Worker update, use `npx wrangler rollback <previous-version-id>` in the service directory. A rollback does not reverse a command already sent to the car.
