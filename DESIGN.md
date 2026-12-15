# My Deepal — iOS Design System

Native SwiftUI design system for the **My Deepal** iPhone app (`ios/MyDeepal/`) and its WidgetKit / ActivityKit extensions (`ios/MyDeepalWidgets/`).

## Visual Direction

- **Adaptive Automotive Utility:** Cool mineral daylight palette in Light Mode and obsidian-graphite night palette in Dark Mode, following iPhone appearance (`Match iPhone`) by default with explicit `Light` and `Dark` overrides in Settings.
- **50/50 Split Hero:** Dual-powertrain energy levels (left 50%) paired at matched height beside a vertically oriented nose-up Deepal S05 with 4-corner PSI callouts and a tactile roof lock control (right 50%). Falls back to a vertical stack at accessibility Dynamic Type sizes (`dynamicTypeSize.isAccessibilitySize`).
- **Consistent Native Controls:** 100% native iOS 26 controls, Liquid Glass navigation chrome and toast capsules, and uniform native automotive SF Symbols (no custom wireframe canvases or redundant section subtitles).

- **Two Sections on the Tab Bar:** `Car` (cloud state and controls) and `Diagnostics` (OBD dongle: 12 V battery, fault codes, range extender, drive log). Diagnostics uses the same cards, caption-weight card titles (`CardTitle`) and label-over-value readings (`Reading`) in two- and three-column rows split by hairlines; warning and alarm tints appear only on a low battery or a stored fault code.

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
- **Action Tiles (`Theme.tileRadius = 16pt`):** Standalone tactile command tiles directly on `Theme.ground` (`minHeight: 66pt`). Flagged states layer `Theme.warn` softly over `Theme.surface` so tiles remain crisp without muddying.
- **Inner Controls (`Theme.controlRadius = 13pt` / `.capsule`):** Preset buttons, unified `− 28° +` temperature capsule stepper, and fixed-width (`minWidth: 82pt`) column-aligned seat level pickers.

## Typography & Hierarchy

- **Font:** System SF Pro with Dynamic Type text styles (`.largeTitle`, `.headline`, `.subheadline`, `.footnote`, `.caption`, `.caption2`).
- **Numeric Telemetry:** `.monospacedDigit()` on every percentage, range, amperage, duration, temperature, tire PSI, and timestamp.
- **Touch Targets & Motion:** ≥44×44pt interactive targets on every button/control; honors `@Environment(\.accessibilityReduceMotion)` on press animations, fan rotation, and toast transitions.

## Iconography & Asset Provenance

- **Vehicle Top-Down Asset (`ios/MyDeepal/Assets.xcassets/CarTop.imageset/car-top.png`):** Originates from `homey-deepal` by `hrkvalvik` (built on `ha-deepal-alternative` by `Sunek0`, MIT licence — credited in Settings → About). Stored horizontal (nose left) and rotated `+90°` clockwise in `CarStagePanel` so the nose points up and tire readouts match natural driver orientation (FL top-left, FR top-right, RL bottom-left, RR bottom-right).
- **Icons:** 100% native Apple SF Symbols (`lock.fill`, `lock.open.fill`, `car.window.left`, `suv.side.rear.open.fill`, `headlight.high.beam.fill`, `horn.blast.fill`, `fan.fill`, `flame.fill`, `snowflake`, `carseat.left.and.heat.waves.fill`, `carseat.left.fan.fill`, `carseat.right.and.heat.waves.fill`, `carseat.right.fan.fill`, `steeringwheel.and.heat.waves`, `bolt.fill`, `fuelpump.fill`).
