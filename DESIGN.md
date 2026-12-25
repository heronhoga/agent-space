# Agent TouchBar Design System

## Design Read

Reading this as: native macOS split-pane agent inspector and Touch Bar utility for software engineers running multiple local coding agents, in a calm high-density macOS inspector style, dial `ENERGY 1 / RHYTHM 2 / MOTION 1`.

Dial: ENERGY 1 / RHYTHM 2 / MOTION 1

## Product Job and Focal Hierarchy

- **Touch Bar Left Strip**: Answer one glance question while working in any app: *which local agents are running, complete, or blocked waiting for my input?* Clicking any agent chip opens the inspector window focused on that session.
- **Inspector Window**: Let the user inspect the clicked agent's exact prompt, blocking question or active tool step, workspace, and chronological activity, then jump straight to the owning terminal or editor window.
- **Focal Point**:
  - On the Touch Bar: any session in `Needs Input` state takes visual priority via a solid amber surface (`#F59E0B` with `#111827` text, `8.26:1`), sorted leftmost next to the hardware `esc` key.
  - In the Inspector Window: the selected session's status header and primary `Focus Terminal` action form the single focal anchor on the right pane; all metadata and logs defer to it in weight and contrast.

## Identity Motif

Colorful rounded-square vector brand tiles (`Claude` terracotta `#BE4F2A` with cream `#FFFBF7` 12-ray sunburst, `OpenAI` emerald `#0D8266` with `#FFFFFF` 6-loop knot, `Antigravity` cobalt `#1D4ED8` with `#FFFFFF` delta and `#BAE6FD` orbital arc, `Gemini` indigo `#5542DC` with `#FFFFFF` 4-point star, `Aider` forest `#14532D` with `#4ADE80` `>_` prompt, and `Cursor` charcoal `#1E293B` with `#38BDF8` top facet and `#F8FAFC` cube; all `>= 4.6:1` glyph-to-tile contrast), paired with compact status pills (`? Input`, `> Running`, `✓ Done`, `! Failed`) and `12pt` horizontal Touch Bar chip padding so icons never touch button borders.

## Color Palette and Measured WCAG Contrast

The active palette uses neutral slate surfaces, **one primary cobalt accent** for selection and primary actions, and semantic state tokens strictly bound to real agent execution states. Both **Light** and **Dark** window themes ship as first-class modes with a live theme toggle.

### Light Theme Tokens

| Token | Hex | Paired Background | Measured Contrast | Usage |
| :--- | :--- | :--- | :--- | :--- |
| `canvas` | `#F4F5F7` | N/A | N/A | Window base and roster background |
| `surface` | `#FFFFFF` | N/A | N/A | Detail pane and input background |
| `textPrimary` | `#111827` | `#F4F5F7` / `#FFFFFF` | `16.26:1` / `17.74:1` | Headings, session titles, task copy |
| `textSecondary` | `#374151` | `#F4F5F7` / `#FFFFFF` | `9.45:1` / `10.31:1` | Step descriptions, specification values |
| `textMuted` | `#4B5563` | `#F4F5F7` / `#FFFFFF` | `6.93:1` / `7.56:1` | Timestamps, field labels, secondary metadata |
| `borderControl` | `#64748B` | `#F4F5F7` / `#FFFFFF` | `4.36:1` / `4.76:1` | Interactive control boundaries and focusable outlines (>= 3:1 non-text) |
| `dividerSubtle` | `#D1D5DB` | `#FFFFFF` | Structural hairline | Non-interactive section rules paired with spacing |
| `accentPrimary` | `#1D4ED8` | `#FFFFFF` text on `#1D4ED8` | `6.70:1` | Primary CTA fill, active filter indicator, keyboard focus ring (`6.14:1` on canvas) |
| `statusNeedsInput` | `#78350F` on `#FEF3C7` | Badge fill | `8.15:1` | `Needs Input` status badge and prompt callout |
| `statusInProgress` | `#1E3A8A` on `#DBEAFE` | Badge fill | `8.49:1` | `In Progress` status badge |
| `statusComplete` | `#064E3B` on `#D1FAE5` | Badge fill | `8.57:1` | `Complete` status badge |
| `statusError` | `#7F1D1D` on `#FEE2E2` | Badge fill | `8.20:1` | `Failed` status badge and error banner |

### Dark Theme Tokens

| Token | Hex | Paired Background | Measured Contrast | Usage |
| :--- | :--- | :--- | :--- | :--- |
| `canvas` | `#111317` | N/A | N/A | Window base and roster background |
| `surface` | `#1A1D24` | N/A | N/A | Detail pane and input background |
| `textPrimary` | `#F3F4F6` | `#111317` / `#1A1D24` | `16.90:1` / `15.33:1` | Headings, session titles, task copy |
| `textSecondary` | `#D1D5DB` | `#1A1D24` | `11.45:1` | Step descriptions, specification values |
| `textMuted` | `#9CA3AF` | `#111317` / `#1A1D24` | `7.32:1` / `6.64:1` | Timestamps, field labels, secondary metadata |
| `borderControl` | `#6B7280` | `#1A1D24` | `3.49:1` | Interactive control boundaries (>= 3:1 non-text) |
| `dividerSubtle` | `#2A2F3A` | `#1A1D24` | Structural hairline | Non-interactive section rules paired with spacing |
| `accentPrimary` | `#60A5FA` | `#0B1120` text on `#60A5FA` | `7.41:1` | Primary CTA fill, active filter indicator, keyboard focus ring (`6.63:1` on surface) |
| `statusNeedsInput` | `#FEF3C7` on `#78350F` | Badge fill | `8.15:1` | `Needs Input` status badge and prompt callout |
| `statusInProgress` | `#DBEAFE` on `#1E3A8A` | Badge fill | `8.49:1` | `In Progress` status badge |
| `statusComplete` | `#D1FAE5` on `#064E3B` | Badge fill | `8.57:1` | `Complete` status badge |
| `statusError` | `#FEE2E2` on `#7F1D1D` | Badge fill | `8.20:1` | `Failed` status badge and error banner |

### Touch Bar OLED Strip Tokens

| Token | Hex | Paired Background | Measured Contrast | Usage |
| :--- | :--- | :--- | :--- | :--- |
| `oledBase` | `#000000` | N/A | N/A | Hardware Touch Bar OLED ground |
| `chipSurface` | `#1C1F26` | `#000000` | N/A | Standard Touch Bar agent chip fill |
| `chipText` | `#F9FAFB` | `#1C1F26` | `15.78:1` | Agent name and status label on Touch Bar |
| `chipNeedsInputFill` | `#F59E0B` | `#111827` text on `#F59E0B` | `8.26:1` | High-priority Touch Bar chip fill when user input is required |
| `chipInProgressBorder` | `#60A5FA` | `#000000` | `8.26:1` | `1.5pt` Touch Bar border marking active execution |
| `chipCompleteBorder` | `#34D399` | `#000000` | `10.92:1` | `1pt` Touch Bar border marking completed turn |

## Typography and Zoom Scale

- **UI Sans (`SF Pro` system font)**: Native macOS legibility at dense inspector sizes (`11pt` metadata, `12.5pt` list copy, `13pt` body, `18pt` focal workspace title).
- **Technical Mono (`SF Mono` system monospaced font)**: Reserved strictly for file paths, process IDs, TTY identifiers, timestamps, and tool command strings. Never used for prose headings.
- **User Text Zoom**: Built-in `100%`, `125%`, `150%`, and `200%` text scaling (`Cmd+=`, `Cmd+-`, `Cmd+0`, plus toolbar selector) with wrapping vertical containers so all text resizes up to `200%` without clipping or horizontal overflow.

## Geometry, Spacing, and Rhythm

- **Border Radius Hierarchy**:
  - `4pt`: Provider monogram stamps and keyboard shortcut keycaps.
  - `6pt`: Buttons, search field, status badges, and `30pt`-high Touch Bar chips.
  - `8pt`: Attention callout block and modal sheet containers.
  - Zero full-capsule pill shapes across buttons, cards, or badges.
- **Spacing Scale**: `4pt`, `8pt`, `12pt`, `16pt`, `24pt`. Tight `8pt`/`12pt` internal grouping paired with `24pt` vertical rhythm breaks between the focal header, flat specification grid, and chronological activity log.
- **No Nested Boxes**: Detail sections sit directly on the `surface` plane separated by `24pt` whitespace and single hairline dividers rather than cards-inside-cards.

## Motion and Accessibility Rules

- **MOTION 1**: Zero endless pulse animations, zero glowing status dots, zero auto-looping spinners. Status changes update crisply in place; hover and press states change fill and border contrast cleanly and honor `accessibilityDisplayShouldReduceMotion`.
- **Pointer and Keyboard**: Every enabled interactive button, filter tab, and session row displays the pointing-hand cursor on hover, exposes a visible `2pt` focus ring (`>= 6.14:1` contrast), and operates via `Tab`, `Up`/`Down` arrows, `Enter`/`Space`, and `Escape`.
- **Mandatory Data States**:
  - **Loading**: Explicit message naming process and transcript discovery in progress.
  - **Empty (First Run vs Filtered)**: Explains why no sessions appear and provides direct actions (`Configure Hooks`, `Load [SIMULATED] Test Sessions`, or `Reset Filters`).
  - **Error**: Names the unreadable path or failed parser and provides a `Retry Scan` action.

## One-Line Decision Log (R-31)

- **Why neutral slate + single cobalt accent**: Keeps visual calm across hours of background monitoring so amber `Needs Input` alerts immediately stand out when an agent blocks.
- **Why both Light and Dark themes with live toggle**: Engineers run mixed daytime light desktops and dark terminal setups, so both modes must work with verified AA contrast.
- **Why split inspector layout instead of a 4-stat-card dashboard**: The user's real task is selecting a running agent from the Touch Bar and reading what it needs right now, not viewing aggregate vanity charts.
- **Why colorful self-contained brand logo tiles**: User requested distinct brand colors per agent (`Claude`, `Antigravity`, `OpenAI`, etc.) for instant provider recognition on the Touch Bar and window; confining brand color to the small rounded icon tile preserves neutral UI surfaces and clear status hierarchy.
- **Why 12pt horizontal padding via custom Touch Bar button cell**: Prevents leading icons (including on the `No agents` chip) from touching the rounded button border on the 30pt Touch Bar strip.
- **Why single compact toolbar and inline metadata line instead of multi-bar headers and prose instructions**: Keeps the inspector focused on live agent state rather than explaining the UI to the user.
- **Why 4pt/6pt/8pt stepped radii instead of pills**: Distinguishes static monogram stamps (`4pt`) from interactive controls (`6pt`) and callout panels (`8pt`).
- **Why static geometric symbols (`?`, `>`, `✓`, `!`) instead of pulsing colored dots**: Communicates state to color-blind users and honors `MOTION 1` without distracting peripheral flicker on the Touch Bar.
- **Why whitespace + hairline dividers instead of nested cards**: Eliminates container clutter so long prompts, paths, and tool commands have maximum horizontal breathing room.
