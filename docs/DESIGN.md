# EchoLink Design System

EchoLink uses a **dark-only** Material 3 theme across Android and iOS, defined in [`lib/core/theme/app_theme.dart`](../lib/core/theme/app_theme.dart).

## Color Tokens

| Token | Hex | Usage |
| :--- | :--- | :--- |
| `AppColors.background` | `#15162B` | Scaffold background, dark text on `accent`, `partner`, and `danger` buttons, native launch screens |
| `AppColors.surface` | `#1F2140` | Cards, navigation bar/rail, modal dialogs |
| `AppColors.surfaceElevated` | `#2B2E55` | Input fields, secondary button fill, active navigation indicator |
| `AppColors.border` | `#454980` | Lines, borders, dividers (**never** text or status labels) |
| `AppColors.accent` | `#FFC15E` | Me / my actions, primary buttons |
| `AppColors.partner` | `#5ED3E6` | Partner / incoming audio |
| `AppColors.success` | `#6EE7A8` | Connected state |
| `AppColors.textPrimary` | `#F4F3FF` | Primary headings, body text, icons |
| `AppColors.textSecondary` | `#B4B5D6` | Secondary/muted text (`textMuted` alias) |
| `AppColors.danger` | `#FF5D73` | Stop, End, Delete, Unpair, and error states |

No hardcoded hex colors or `Colors.*` constants are permitted outside `app_theme.dart`.

## Layout & Navigation

- **Responsive 3-Tab Workspace**:
  - Narrow screens (`< 720px`): bottom `NavigationBar` with **Talk**, **Map**, **Settings**.
  - Wide screens (`>= 720px`): left `NavigationRail` with the same three destinations.
- **Single-Place Actions**: Every action appears in exactly one location:
  - **Talk**: Link stage (my amber avatar, partner aqua avatar, state-driven link curve), circular main mic/listen button with Mute & Speaker/Earpiece beside it, three action tiles (Voice Call, Video Call, Send tone), and live status strip.
  - **Map**: Interactive map, recenter control, one Share Location / Stop Sharing toggle (Transmitter), and secondary history list.
  - **Settings**: Allow partner tones switch, standing microphone consent, Permissions, Connection Diagnostics, Relay usage, Delete Location History, Unpair, and Sign Out.
- **Persistent Banners**: Incoming requests and active call banners remain visible across all tabs.

## Copy, Confirmation & Accessibility

- **Concise Text**: Only actionable labels and one-line status, consent, permission, or error messages.
- **Destructive Confirmations**: Always require explicit confirmation before **Delete Location History** or **Unpair**.
- **Accessibility**: Minimum `48dp` touch targets; icon-only buttons require `tooltip` and semantic labels; respect `MediaQuery.disableAnimations`.
