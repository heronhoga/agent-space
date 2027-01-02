# AgentSpace Design System

## Design Read

Reading this as: native macOS split-pane agent inspector and Touch Bar utility for software engineers running multiple local coding agents, in a calm high-density macOS inspector style harmonized with the three-tier stacked capsule brand mark (`#98CEFE` sky blue and `#89FFF1` aqua mint), dial `ENERGY 1 / RHYTHM 2 / MOTION 1`.

Dial: ENERGY 1 / RHYTHM 2 / MOTION 1

## Product Job and Focal Hierarchy

- **Touch Bar Left Strip**: Answer one glance question while working in any app: *which local agents are running, complete, or blocked waiting for my input?* Clicking any agent chip focuses its owning terminal or workspace window directly.
- **Inspector Window**: Let the user inspect the selected agent's exact prompt, blocking question or active tool step, workspace, and chronological activity, then jump straight to the owning terminal or editor window.
- **Focal Point**:
  - On the Touch Bar: any session in `Needs Input` state takes visual priority via a solid warm amber surface (`#FBBF24` with `#0E1B2A` ink text, `10.41:1`), sorted leftmost next to the hardware `esc` key so blocked prompts never blend into cool sky/aqua active chips.
  - In the Inspector Window: the selected session's status header and primary `Go to Terminal` action form the single focal anchor on the right pane; all metadata and logs defer to it in weight and contrast.

## Identity Motif

- **App Mark**: Three centered full-capsule tiers stacked in ascending width inside a deep marine midnight macOS squircle tile (`#0F1B2D` to `#162740` with `#2B4466` rim): short sky blue top (`#98CEFE`, `10.37:1`), medium aqua mint center (`#89FFF1`, `14.52:1`), and wide sky blue base (`#98CEFE`). The same three-tier capsule pyramid scales down cleanly to a monochrome template glyph in the macOS menu bar.
- **Provider Tiles**: Distinct rounded-square vector brand tiles (`Claude` terracotta `#BE4F2A` with cream `#FFFBF7` 12-ray sunburst, `OpenAI` emerald `#0D8266` with `#FFFFFF` 6-loop knot, `Antigravity` white tile with multi-color arch, `Gemini` indigo `#5542DC` with `#FFFFFF` 4-point star, `Aider` forest `#14532D` with `#4ADE80` `>_` prompt, and `Cursor` charcoal `#1E293B` with `#38BDF8` top facet and `#F8FAFC` cube), paired with compact status pills (`? Input`, `> Running`, `✓ Done`, `! Failed`) and `11pt-12pt` horizontal Touch Bar chip padding so icons never touch button borders.

## Color Palette and Measured WCAG Contrast

The palette derives directly from the three-tier sky-and-aqua app icon: glacial mist (`#F4F9FD`) and deep ocean midnight (`#0B131E`) neutral surfaces, **one primary sky-ocean accent** (`#0369A1` in Light, exact logo sky `#98CEFE` in Dark) for selection and primary actions, and semantic execution-state tokens pairing sky blue (`In Progress`) and aqua mint (`Complete`) with high-contrast warm amber (`Needs Input`) and rose (`Failed`). Both **Light** and **Dark** window themes ship as first-class modes with a live theme toggle.

### Light Theme Tokens

| Token | Hex | Paired Background | Measured Contrast | Usage |
| :--- | :--- | :--- | :--- | :--- |
| `canvas` | `#F4F9FD` | N/A | N/A | Glacial ice window base and roster background |
| `surface` | `#FFFFFF` | N/A | N/A | Detail pane and input background |
| `surfaceSubtle` | `#EAF3FA` | N/A | N/A | Subtle header bars and code chrome |
| `rowHover` | `#E6F3FC` | N/A | N/A | Hover surface tint |
| `rowSelected` | `#D6ECFF` | `#0E1B2A` text on `#D6ECFF` | `14.31:1` | Selected session row surface |
| `textPrimary` | `#0E1B2A` | `#F4F9FD` / `#FFFFFF` | `16.39:1` / `17.37:1` | Headings, session titles, task copy |
| `textSecondary` | `#2F4359` | `#F4F9FD` / `#FFFFFF` | `9.58:1` / `10.15:1` | Step descriptions, specification values |
| `textMuted` | `#4E647B` | `#F4F9FD` / `#FFFFFF` | `5.77:1` / `6.12:1` | Timestamps, field labels, secondary metadata |
| `borderControl` | `#5A728A` | `#F4F9FD` / `#FFFFFF` | `4.71:1` / `4.99:1` | Interactive control boundaries and focusable outlines (>= 3:1 non-text) |
| `dividerSubtle` | `#D4E4F2` | `#FFFFFF` | Structural hairline | Non-interactive section rules paired with spacing |
| `accentPrimary` | `#0369A1` | `#FFFFFF` text on `#0369A1` | `5.93:1` | Primary CTA fill, active filter indicator, keyboard focus ring (`5.60:1` on canvas) |
| `statusNeedsInput` | `#78350F` on `#FEF3C7` | Badge fill | `8.15:1` | `Needs Input` status badge and prompt callout |
| `statusInProgress` | `#0C4A6E` on `#D6ECFF` | Badge fill | `7.79:1` | `In Progress` status badge (logo sky blue family) |
| `statusComplete` | `#0F5149` on `#CCFBF1` | Badge fill | `8.13:1` | `Complete` status badge (logo aqua mint family) |
| `statusError` | `#881337` on `#FFE4E6` | Badge fill | `7.97:1` | `Failed` status badge and error banner |

### Dark Theme Tokens

| Token | Hex | Paired Background | Measured Contrast | Usage |
| :--- | :--- | :--- | :--- | :--- |
| `canvas` | `#0B131E` | N/A | N/A | Deep ocean midnight window base and roster background |
| `surface` | `#131E2E` | N/A | N/A | Detail pane and input background |
| `surfaceSubtle` | `#0F1826` | N/A | N/A | Subtle header bars and code chrome |
| `rowHover` | `#1B2A40` | N/A | N/A | Hover surface tint |
| `rowSelected` | `#163654` | `#F0F7FC` text on `#163654` | `11.49:1` | Selected session row surface |
| `textPrimary` | `#F0F7FC` | `#0B131E` / `#131E2E` | `17.24:1` / `15.50:1` | Headings, session titles, task copy |
| `textSecondary` | `#C8D9E8` | `#131E2E` | `11.61:1` | Step descriptions, specification values |
| `textMuted` | `#8FA7BE` | `#0B131E` / `#131E2E` | `7.49:1` / `6.74:1` | Timestamps, field labels, secondary metadata |
| `borderControl` | `#5E7791` | `#131E2E` | `3.61:1` | Interactive control boundaries (>= 3:1 non-text) |
| `dividerSubtle` | `#213247` | `#131E2E` | Structural hairline | Non-interactive section rules paired with spacing |
| `accentPrimary` | `#98CEFE` | `#091524` text on `#98CEFE` | `11.01:1` | Primary CTA fill, active filter indicator, keyboard focus ring (exact logo sky; `10.05:1` on surface) |
| `statusNeedsInput` | `#FDE68A` on `#6B3410` | Badge fill | `7.94:1` | `Needs Input` status badge and prompt callout |
| `statusInProgress` | `#98CEFE` on `#123A5C` | Badge fill | `7.05:1` | `In Progress` status badge (exact logo sky) |
| `statusComplete` | `#89FFF1` on `#0F4441` | Badge fill | `9.17:1` | `Complete` status badge (exact logo aqua mint) |
| `statusError` | `#FECDD3` on `#631A2D` | Badge fill | `8.67:1` | `Failed` status badge and error banner |

### Touch Bar OLED Strip Tokens

| Token | Hex | Paired Background | Measured Contrast | Usage |
| :--- | :--- | :--- | :--- | :--- |
| `oledBase` | `#000000` | N/A | N/A | Hardware Touch Bar OLED ground |
| `chipSurface` | `#131E2E` | `#000000` | N/A | Standard Touch Bar agent chip fill |
| `chipText` | `#F0F7FC` | `#131E2E` | `15.50:1` | Agent name and status label on Touch Bar |
| `chipNeedsInputFill` | `#FBBF24` | `#0E1B2A` text on `#FBBF24` | `10.41:1` | High-priority Touch Bar chip fill when user input is required |
| `chipInProgressBorder` | `#98CEFE` | `#000000` | `12.59:1` | `1.5pt` Touch Bar border marking active execution (exact logo sky) |
| `chipCompleteBorder` | `#89FFF1` | `#000000` | `17.64:1` | `1pt` Touch Bar border marking completed turn (exact logo aqua mint) |
| `chipErrorFill` | `#631A2D` | `#FECDD3` text on `#631A2D` | `8.67:1` | Failed Touch Bar chip fill and border |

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

- **Why glacial mist / deep ocean midnight + sky-aqua accents**: Harmonizes the entire inspector and Touch Bar with the three-tier stacked capsule brand mark (`#98CEFE` sky blue, `#89FFF1` aqua mint) while keeping warm amber `Needs Input` alerts unmistakably distinct from cool active states.
- **Why both Light and Dark themes with live toggle**: Engineers run mixed daytime light desktops and dark terminal setups, so both modes must work with verified AA contrast.
- **Why split inspector layout instead of a 4-stat-card dashboard**: The user's real task is selecting a running agent from the Touch Bar and reading what it needs right now, not viewing aggregate vanity charts.
- **Why colorful self-contained brand logo tiles**: User requested distinct brand colors per agent (`Claude`, `Antigravity`, `OpenAI`, etc.) for instant provider recognition on the Touch Bar and window; confining brand color to the small rounded icon tile preserves neutral UI surfaces and clear status hierarchy.
- **Why 12pt horizontal padding via custom Touch Bar button cell**: Prevents leading icons (including on the `No agents` chip) from touching the rounded button border on the 30pt Touch Bar strip.
- **Why single compact toolbar and inline metadata line instead of multi-bar headers and prose instructions**: Keeps the inspector focused on live agent state rather than explaining the UI to the user.
- **Why 4pt/6pt/8pt stepped radii instead of pills**: Distinguishes static monogram stamps (`4pt`) from interactive controls (`6pt`) and callout panels (`8pt`).
- **Why static geometric symbols (`?`, `>`, `✓`, `!`) instead of pulsing colored dots**: Communicates state to color-blind users and honors `MOTION 1` without distracting peripheral flicker on the Touch Bar.
- **Why whitespace + hairline dividers instead of nested cards**: Eliminates container clutter so long prompts, paths, and tool commands have maximum horizontal breathing room.
