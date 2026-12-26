# EchoLink Design System — Tactile Hardware Theme

EchoLink uses a **dark-only tactile hardware** Material 3 theme across Android and iOS, defined in [`lib/core/theme/app_theme.dart`](../lib/core/theme/app_theme.dart), with reusable hardware primitives in [`lib/widgets/tactile/`](../lib/widgets/tactile/tactile.dart).

## Color Tokens

| Token | Hex | Usage |
| :--- | :--- | :--- |
| `AppColors.background` | `#15162B` | Scaffold chassis background, dark text on `accent`, `partner`, and `danger` keys, native launch screens |
| `AppColors.surface` | `#1F2140` | Raised panel surfaces, navigation bar/rail, modal dialogs |
| `AppColors.surfaceElevated` | `#2B2E55` | Input fields, secondary key fill, active navigation indicator |
| `AppColors.surfaceHighlight` | `#3A3E70` | Light top bevel edge on raised panels and keys |
| `AppColors.surfaceShadow` | `#0A0B18` | Soft bottom shadow on raised panels and keys |
| `AppColors.wellBackground` | `#101122` | Recessed readout wells, LED housings, switch tracks |
| `AppColors.wellBorder` | `#2B2E55` | Recessed well inner bevel |
| `AppColors.border` | `#454980` | Lines, borders, dividers (**never** text or status labels) |
| `AppColors.accent` | `#FFC15E` | Amber: Me / my actions, primary keys |
| `AppColors.partner` | `#5ED3E6` | Aqua: Partner / incoming audio |
| `AppColors.success` | `#6EE7A8` | Green: Connected state |
| `AppColors.textPrimary` | `#F4F3FF` | Primary headings, body text, icons |
| `AppColors.textSecondary` | `#B4B5D6` | Secondary/muted text (`textMuted` alias) |
| `AppColors.danger` | `#FF5D73` | Red: Stop, End, Delete, Unpair, and error states |

No hardcoded hex colors or `Colors.*` constants are permitted outside `app_theme.dart`.

## Tactile Hardware Primitives

- **`TactilePanel`** ([`tactile_panel.dart`](../lib/widgets/tactile/tactile_panel.dart)): Raised surface with a `surfaceHighlight` top edge and `surfaceShadow` bottom shadow.
- **`TactileWell` / `TactileReadout`**: Recessed well (`wellBackground`) with `AppColors.monoStyle` tabular monospace digits for timers, coordinates, and quotas.
- **`TactileKey` / `TactileLatchingKeys`**: Physical keys that visibly travel down `2px` on press with `HapticFeedback.lightImpact()`, flatten when disabled, and latch for segmented choices.
- **`TactileLed`**: Glowing LED dot always paired with a text label (never color alone).
- **`TactileSwitch` / `TactileSwitchTile`**: Physical rocker/slide switch with a recessed track, raised thumb, and `48dp` target.

## Layout & Navigation

- **Responsive 3-Tab Workspace**:
  - Narrow screens (`< 720px`): bottom `NavigationBar` with **Talk**, **Map**, **Settings**.
  - Wide screens (`>= 720px`): left `NavigationRail` with the same three destinations.
- **Single-Place Actions**: Every action appears in exactly one location:
  - **Talk**: Link stage (my amber avatar, partner aqua avatar, state-driven link curve), circular main mic/listen button with Mute & Speaker/Earpiece beside it, Talk Back / Mute Mic when listening, three action keys (Voice Call, Video Call, Send tone), and LED status strip.
  - **Map**: Interactive map with role-labeled markers (amber `You`, aqua partner name), recenter control, one Share Location / Stop Sharing key (Transmitter), D1 quota & background permission readout, settings shortcuts, and secondary history list.
  - **Settings**: Allow partner tones switch, standing microphone consent, Permissions (Microphone, Camera, Location, Notification, Bluetooth), Connection Diagnostics, Relay usage, Delete Location History, Unpair, and Sign Out.
- **Persistent Overlays & Banners**: Incoming requests, dismissible errors, and active call screens/banners remain visible across all tabs and above pushed routes.

## Copy, Confirmation & Accessibility

- **Concise Text**: Only actionable labels and one-line status, consent, permission, or error messages.
- **Destructive Confirmations**: Always require explicit confirmation before **Delete Location History** or **Unpair**.
- **Accessibility**: Minimum `48dp` touch targets; icon-only buttons require `tooltip` and semantic labels; respect `MediaQuery.disableAnimations`.
