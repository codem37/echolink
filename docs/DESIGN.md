# EchoLink Design System — Obsidian Signal (Precision Dark)

EchoLink uses a **Precision Dark ("Obsidian Signal")** Material 3 theme across Android and iOS, defined in [`lib/core/theme/app_theme.dart`](../lib/core/theme/app_theme.dart).

## Color Tokens

| Token | Hex | Usage |
| :--- | :--- | :--- |
| `AppColors.background` | `#0B0E11` | Deep matte slate scaffold background (OLED-friendly) |
| `AppColors.surface` | `#141920` | Cards, panels, navigation bar/rail |
| `AppColors.surfaceElevated` | `#1E2530` | Secondary buttons, dialogs, subtle elevated surfaces |
| `AppColors.wellBackground` | `#0F1318` | Input fields, monospace readout strips |
| `AppColors.border` | `#2A3340` | Clean 1px hairlines and dividers |
| `AppColors.accent` | `#10E5A5` | Primary actions, active waveform, connected state |
| `AppColors.partner` | `#38BDF8` | Partner indicator, incoming audio, remote map pin |
| `AppColors.warning` | `#F59E0B` | Connecting / reconnecting / muted / TURN warning |
| `AppColors.danger` | `#EF4444` | Stop / end call / destructive actions / errors |
| `AppColors.textPrimary` | `#F1F5F9` | Primary readable text on dark surfaces |
| `AppColors.textSecondary` | `#94A3B8` | Secondary labels, timestamps, metadata |
| `AppColors.textMuted` | `#64748B` | Subtle hints, disabled states |

## Native Splash & Launch Screens
Update Android (`values/colors.xml`, `values-v31/styles.xml`) and iOS (`LaunchScreen.storyboard`) background colors to `#0B0E11` so launch matches the app canvas seamlessly.
