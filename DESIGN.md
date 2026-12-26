# My Deepal — iOS Design System

Native SwiftUI design system for the **My Deepal** iPhone app (`ios/MyDeepal/`) and its WidgetKit / ActivityKit extensions (`ios/MyDeepalWidgets/`).

## Visual Direction

- **Adaptive Automotive Utility:** Cool mineral daylight palette in Light Mode and obsidian-graphite night palette in Dark Mode, following iPhone appearance (`Match iPhone`) by default with explicit `Light` and `Dark` overrides in Settings.
- **Vehicle overview** pairs a large combined range and lock status with the layered S05. The status line doubles as a shortcut to mileage. Electric and fuel gauges share one baseline below the car. Charge rate and finish time appear only while plugged in. The Tires button switches to the overhead view and preserves the preference. A pressure alarm overrides the angle until it clears.
- **Energy history** keeps visits, mileage and the weekly chart on a separate tab. The chart uses teal for net battery use and green for energy added. Visit detail shows the complete interval, with an explicit EV-only switch for drives. Visit rows name each figure as Battery used, Battery added or Fuel used so a bare percentage is never ambiguous. The rate editor starts with the powertrain and a model shortcut, uses native number entry, explains each value in plain words and opens a searchable currency sheet from the currency row or the code beside a price. The currency defaults to the account country.
- **Consistent Native Controls:** 100% native iOS 26 controls, Liquid Glass navigation chrome and rounded messages with their own space above the tab bar, and uniform native automotive SF Symbols (no custom wireframe canvases or redundant section subtitles).

- **Three tabs** cover Car, Energy and Diagnostics. Lead Diagnostics with live OBD charge and optional estimated kWh. Mute and date the last reading when offline. Keep the on-demand S05 scan separate, with its own timestamp and dashes for missing data. Use label-over-value rows that stack for larger text. Follow with 12 V readings, fault codes, the range extender and the drive log.

## Color Tokens (`Assets.xcassets` + `Theme.swift`)

| Token | Light | Dark | Role |
|---|---|---|---|
| `Ground` | `#F2F4F8` | `#090C10` | App canvas & grouped form background |
| `Surface` | `#FFFFFF` | `#131820` | Primary cards, action tiles, form rows |
| `Well` | `#ECEFF4` | `#1C232F` | Recessed control pills, steppers, preset buttons |
| `Muted` | `#556272` | `#8E9BAE` | Secondary labels & metadata (≥5.3:1 on Surface/Ground) |
| `AccentColor` | `#007685` | `#3AD6CE` | Deepal glacial teal (primary interactive accent, active climate) |
| `Charging` | `#15804E` | `#34D37B` | Active EV charging & success indicators |
| `Heat` | `#D45B12` | `#FF8C3B` | Cabin heat preset & active seat heating |
| `Cool` | `#1570D6` | `#52A6FF` | Cabin cool preset & active seat ventilation |
| `Warn` | `#B94E07` | `#FFA54C` | Unlocked doors, open windows/trunk, low battery/fuel, warning lights |
| `Alarm` | `#C4221C` | `#FF6B63` | Low tire pressure alarm, urgent alerts, errors |

## Surface & Radius System

- **Cards (`Theme.cardRadius = 22pt`):** Continuous rounded corners, `Theme.surface` fill, `0.6pt` (`primary @ 6.5%`) border in Light Mode / `0.8pt` (`white @ 8.5%`) machined hairline in Dark Mode, subtle elevation shadow. Optional semantic `borderTint` for active/alert states.
- **Quick controls** use 52 pt circular buttons with visible action labels on `Theme.ground`. Flagged states layer `Theme.warn` softly over `Theme.surface` so tiles remain crisp without muddying.
- **Inner Controls (`Theme.controlRadius = 13pt` / `.capsule`):** Preset buttons, unified `− 28° +` temperature capsule stepper, and fixed-width (`minWidth: 82pt`) column-aligned seat level pickers.

## Typography & Hierarchy

- **Font:** System SF Pro with Dynamic Type text styles (`.largeTitle`, `.headline`, `.subheadline`, `.footnote`, `.caption`, `.caption2`).
- **Numeric Telemetry:** `.monospacedDigit()` on every percentage, range, amperage, duration, temperature, tire PSI, and timestamp.
- **Touch Targets & Motion:** ≥44×44pt interactive targets on every button/control; honors `@Environment(\.accessibilityReduceMotion)` on press animations, fan rotation, and toast transitions.

## Iconography & Asset Provenance

- The layered S05 artwork in `Assets.xcassets/S05` comes from `ha-deepal-alternative`, revision `f448ea27244fb0bef7cd0237924a47d263639302`, under MIT. Original PNGs from `frontend/assets/s05/estado_isometrico` share one coordinate space. `VehicleArtwork` stacks far doors, trunk, body, hood, near doors and window layers. Text reports openings independently. The notice ships in `Resources/S05-LICENSE.txt`.

- **Vehicle Top-Down Asset (`ios/MyDeepal/Assets.xcassets/CarTop.imageset/car-top.png`):** Originates from `homey-deepal` by `hrkvalvik` (built on `ha-deepal-alternative` by `Sunek0`, MIT licence — credited in Settings → About). Stored horizontal (nose left) and rotated `+90°` clockwise in `CarStagePanel` so the nose points up and tire readouts match natural driver orientation (FL top-left, FR top-right, RL bottom-left, RR bottom-right).
- **Icons:** 100% native Apple SF Symbols (`lock.fill`, `lock.open.fill`, `car.window.left`, `suv.side.rear.open.fill`, `headlight.high.beam.fill`, `horn.blast.fill`, `fan.fill`, `flame.fill`, `snowflake`, `carseat.left.and.heat.waves.fill`, `carseat.left.fan.fill`, `carseat.right.and.heat.waves.fill`, `carseat.right.fan.fill`, `steeringwheel.and.heat.waves`, `bolt.fill`, `fuelpump.fill`).
