# My Deepal community beta

A self-hosted companion for one owner and one linked vehicle. Independent of Changan. The S05 REEV is the reference car. Other models, including the S07, and gateways outside Pakistan still need owner testing.

| Client | Access | Included |
| --- | --- | --- |
| Android 10 and later | Signed MyDeepal.apk from the project's [Releases](https://github.com/RaiAnsar/my-deepal/releases) when published | Sample car, regional sign-in, dashboard, climate, supported charging controls |
| iPhone | Open your Worker address in Safari and choose Share → Add to Home Screen → Open as Web App → Add | Same mobile dashboard and controls |
| Native iPhone | [Build from source](../README.md#2-build-the-ios-app-ios) | Full app including energy history, Siri, widgets, optional notifications and Bluetooth diagnostics |

The Android preview works without an account. The web app runs from the owner's Worker. There is no public TestFlight invitation. [Apple explains Home Screen web apps here](https://support.apple.com/guide/iphone/open-as-web-app-iphea86e5236/27/ios/27).

<p align="center">
  <img src="screenshots/android.png" alt="Android sample dashboard" width="220" />
  <img src="screenshots/region.png" alt="iPhone gateway and sales country selection" width="220" />
  <img src="screenshots/charging-management.png" alt="Charging with a sample car that supports a charge limit and schedule" width="220" />
</p>

These previews use sample data. Check your vehicle’s own feature list before relying on a control.

## Pair your car

1. Register with Changan in its official app for the correct country and link one vehicle. Use a separate shared vehicle account where supported. A new sign-in can end your existing official app session.
2. Deploy the [companion service](../README.md#1-deploy-the-companion-service-service) to your own Cloudflare account. Keep the generated app token in your password manager. The Worker stores your session and vehicle data. Anyone with the token can access that service and send commands. Never use another person's Worker or post a token, sign-in code or PIN.
3. On Android, check the APK against the published SHA256SUMS before installing. Enter only your Worker’s HTTPS origin. On iPhone open that origin directly in Safari. Connect with the private service token. The mobile dashboard holds it in memory. Disconnect or close the app to end local access. This leaves the Worker running.
4. Choose the gateway and sales country used for the car account. For Pakistan use **Asia · Singapore** and **PK**. Other gateways are **Asia · Changan Connect**, **Europe** and **Latin America**. Use the account’s two-letter country code independently of your current location. Confirm your email code. A paired service keeps its original country, gateway and vehicle when you sign back in.
5. Check the vehicle and last report time. Refresh reads the service’s saved report. It does not wake the vehicle. The sample car never sends commands.

Existing installations should update the Worker first. To enable Safari access, copy the `assets` field from `service/wrangler.example.jsonc` into your own `wrangler.jsonc` and redeploy with the same name and Durable Object binding. Static files are public. Vehicle endpoints still require the app token.

## Charging and climate

On native iOS open **Energy → Charging** or **Settings → Charging**. The limit displayed as reported comes from the car. Selecting a percentage only prepares a request. On cars without advertised support, the native app keeps the experimental control behind a separate disclosure and confirmation.

Scheduled charging requires a reported plan list and advertised support. A blank end time means until full. The phone’s current GMT offset must match the vehicle. A window can span midnight. Remove the existing plan before creating a replacement. Removing a plan can start charging immediately. Multiple active plans or duplicate active identifiers require checking the car directly.

On the native iPhone dashboard, Heat, Cool and the temperature stepper select a target. Tap **Start** or **Apply** to send it. **Stop** always requests climate off, including when the last reading says Off. A second request can take time if the first is still running. Check the next report for climate and vehicle power separately. Stopping climate does not issue a vehicle shutdown command.

A request can be accepted before the car changes. Confirm the next reading and the vehicle display, especially for the first schedule or limit. If climate refuses to stop, check the car directly and report only the error text or numeric result code. Never share private account details.

## Building the Android client

Install JDK 21, Android platform 37.0 and build tools 36.1.0. Set `ANDROID_HOME` if the SDK is outside the standard macOS location. Set `DEEPAL_KEYS` to a private directory outside the checkout containing a signing keystore named `release.jks` with alias `deepal` and the matching password in a permissions-restricted file called `password`. Use the same key for updates. Run `./android/build.sh`. The APK and SHA256SUMS are written to `android/build/`.

The Android package bundles the dashboard assets and uses Android System WebView. It saves only the service origin. Use a current WebView. Back returns to setup. To roll back a Worker update, use `npx wrangler rollback <previous-version-id>` in the service directory. A rollback does not reverse a command already sent to the car.
