# EchoLink Design System

EchoLink uses a **dark-only** Material 3 theme across Android and iOS, built strictly from six palette tokens plus a single danger token defined in [`lib/core/theme/app_theme.dart`](../lib/core/theme/app_theme.dart).

## Color Tokens

| Token | Hex | Usage |
| :--- | :--- | :--- |
| `AppColors.background` | `#051F20` | Scaffold background, primary button label on `#8EB69B`, native launch screens |
| `AppColors.surface` | `#0B2B26` | Cards, navigation bar/rail, modal dialogs |
| `AppColors.surfaceElevated` | `#163832` | Input fields, secondary button fill, active navigation indicator |
| `AppColors.border` | `#235347` | Borders, dividers, secondary button outline (**never** use as a text color) |
| `AppColors.accent` | `#8EB69B` | Primary buttons, active indicators, secondary text |
| `AppColors.textPrimary` | `#DAF1DE` | Primary headings, body text, icons |
| `AppColors.danger` | `#F87171` | **Only** for Stop, End, Delete, Unpair, and error states (with `#051F20` text/icons on red buttons) |

No hardcoded hex colors or `Colors.*` constants are permitted outside `app_theme.dart`.

## Layout & Navigation

- **Responsive 3-Tab Workspace**:
  - Narrow screens (`< 720px`): bottom `NavigationBar` with **Talk**, **Map**, **Settings**.
  - Wide screens (`>= 720px`): left `NavigationRail` with the same three destinations.
- **Single-Place Actions**: Every action appears in exactly one location:
  - **Talk**: Role-based status, one main Start/Stop Sharing or Listen Live button, active Mute and Audio Output controls, Voice Call, Video Call, and Send tone.
  - **Map**: Interactive map, recenter control, one Share Location / Stop Sharing toggle (Transmitter), and secondary history list.
  - **Settings**: Allow partner tones switch, standing microphone consent, Permissions, Connection Diagnostics, Relay usage, Delete Location History, Unpair, and Sign Out.
- **Persistent Banners**: Incoming requests and active call banners remain visible across all tabs.

## Copy, Confirmation & Accessibility

- **Concise Text**: Only actionable labels and one-line status, consent, permission, or error messages.
- **Destructive Confirmations**: Always require explicit confirmation before **Delete Location History** or **Unpair**.
- **Accessibility**: Minimum `48x48` touch targets; icon-only buttons require `tooltip` and semantic labels.
