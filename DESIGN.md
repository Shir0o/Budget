---
name: Budget
description: A private, local-first, zero-based envelope budget.
colors:
  # Every role below has a -night twin: the dark theme's value.
  canvas: "#F2F3F0"
  canvas-night: "#000000"
  surface: "#FFFFFF"
  surface-night: "#111214"
  hairline: "#E1E3DE"
  hairline-night: "#1F2226"
  divider: "#EEF0EC"
  divider-night: "#1A1C1F"
  field-line: "#C9CDC6"
  field-line-night: "#33373C"
  ink: "#17191B"
  ink-night: "#ECEEEA"
  ink-soft: "#3E4348"
  ink-soft-night: "#C4C8C3"
  muted: "#5B6066"
  muted-night: "#9AA09B"
  accent: "#0A6B5C"
  accent-night: "#6CB4FF"
  on-accent: "#FFFFFF"
  on-accent-night: "#031A33"
  problem: "#8F3F09"
  problem-night: "#F4B183"
  hero: "#17191B"
  hero-night: "#0A1626"
  on-hero: "#F2F3F0"
  on-hero-night: "#ECEEEA"
  hero-label: "#B9BEB8"
  hero-label-night: "#9DB3CC"
  problem-on-hero: "#F4B183"
  hero-accent: "#7FD4C1"
  hero-accent-night: "#6CB4FF"
  on-hero-accent: "#0B2B25"
  on-hero-accent-night: "#031A33"
  positive-pill: "#DDEFEA"
  positive-pill-night: "#0D2340"
  positive: "#0A5A4D"
  positive-night: "#8CC4FF"
  zero-pill: "#ECEDEA"
  zero-pill-night: "#1C1E21"
  problem-pill: "#FBE8DA"
  problem-pill-night: "#3A2416"
  problem-fill: "#8F3F09"
  problem-fill-night: "#F4B183"
  selected-row: "#DDE0DA"
  selected-row-night: "#292D32"
  actor-mcp-pill: "#E6E1F5"
  actor-mcp-pill-night: "#241E3D"
  actor-mcp: "#4B3A99"
  actor-mcp-night: "#C7B8F5"
  actor-bank-pill: "#E3EBF7"
  actor-bank-pill-night: "#0F1E33"
  actor-bank: "#24508F"
  actor-bank-night: "#8CB8F2"
  problem-border: "#F3D3BC"
  problem-border-night: "#5A3820"
  subtle: "#F7F8F5"
  subtle-night: "#0A0A0B"
  outline: "#8C928A"
  outline-night: "#6B716C"
  warm-hint: "#5B4A3E"
  warm-hint-night: "#D9C2AE"
  problem-outline: "#A84B0C"
  problem-outline-night: "#C07A4A"
  disabled-fill: "#D5D8D2"
  disabled-fill-night: "#1C1E21"
  disabled-text: "#4A4F54"
  disabled-text-night: "#8A908B"
  summary: "#E7E9E4"
  summary-night: "#1A1C1F"
typography:
  display:
    fontFamily: "IBMPlexSans, sans-serif"
    fontSize: "34px"
    fontWeight: 600
    lineHeight: 1.1
    letterSpacing: "-0.02em"
  headline:
    fontFamily: "IBMPlexSans, sans-serif"
    fontSize: "24px"
    fontWeight: 600
    lineHeight: 1.2
    letterSpacing: "normal"
  title:
    fontFamily: "IBMPlexSans, sans-serif"
    fontSize: "18px"
    fontWeight: 600
    lineHeight: 1.25
    letterSpacing: "normal"
  body:
    fontFamily: "IBMPlexSans, sans-serif"
    fontSize: "15px"
    fontWeight: 400
    lineHeight: 1.4
    letterSpacing: "normal"
  body-dense:
    fontFamily: "IBMPlexSans, sans-serif"
    fontSize: "13px"
    fontWeight: 400
    lineHeight: 1.35
    letterSpacing: "normal"
  caption:
    fontFamily: "IBMPlexSans, sans-serif"
    fontSize: "12px"
    fontWeight: 400
    lineHeight: 1.4
    letterSpacing: "normal"
  label:
    fontFamily: "IBMPlexSans, sans-serif"
    fontSize: "11px"
    fontWeight: 400
    lineHeight: 1.2
    letterSpacing: "0.08em"
  badge:
    fontFamily: "IBMPlexMono, monospace"
    fontSize: "11px"
    fontWeight: 600
    lineHeight: 1.2
    letterSpacing: "normal"
    fontFeature: "tnum"
  button:
    fontFamily: "IBMPlexSans, sans-serif"
    fontSize: "15px"
    fontWeight: 600
    lineHeight: 1.2
    letterSpacing: "normal"
  amount:
    fontFamily: "IBMPlexMono, monospace"
    fontSize: "15px"
    fontWeight: 400
    lineHeight: 1.3
    letterSpacing: "normal"
    fontFeature: "tnum"
  amount-small:
    fontFamily: "IBMPlexMono, monospace"
    fontSize: "13px"
    fontWeight: 500
    lineHeight: 1.3
    letterSpacing: "normal"
    fontFeature: "tnum"
  amount-hero:
    fontFamily: "IBMPlexMono, monospace"
    fontSize: "34px"
    fontWeight: 600
    lineHeight: 1.1
    letterSpacing: "-0.02em"
    fontFeature: "tnum"
rounded:
  row: "8px"
  thumb: "9px"
  field: "10px"
  segment: "12px"
  group: "14px"
  card: "16px"
  sheet: "18px"
  sheet-top: "24px"
  pill: "999px"
spacing:
  xs: "4px"
  sm: "8px"
  md: "12px"
  lg: "16px"
  xl: "24px"
  2xl: "32px"
components:
  button-primary:
    backgroundColor: "{colors.accent}"
    textColor: "{colors.on-accent}"
    typography: "{typography.button}"
    rounded: "{rounded.pill}"
    height: "48px"
    padding: "0 20px"
  button-primary-night:
    backgroundColor: "{colors.accent-night}"
    textColor: "{colors.on-accent-night}"
    typography: "{typography.button}"
    rounded: "{rounded.pill}"
    height: "48px"
    padding: "0 20px"
  button-hero:
    backgroundColor: "{colors.hero-accent}"
    textColor: "{colors.on-hero-accent}"
    typography: "{typography.button}"
    rounded: "{rounded.pill}"
    height: "44px"
    padding: "0 20px"
  button-outlined:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.ink}"
    typography: "{typography.button}"
    rounded: "{rounded.pill}"
    height: "48px"
    padding: "0 18px"
  button-disabled:
    backgroundColor: "{colors.disabled-fill}"
    textColor: "{colors.disabled-text}"
    typography: "{typography.button}"
    rounded: "{rounded.pill}"
    height: "48px"
    padding: "0 20px"
  button-toolbar:
    backgroundColor: "{colors.accent}"
    textColor: "{colors.on-accent}"
    typography: "{typography.button}"
    rounded: "{rounded.pill}"
    height: "44px"
    padding: "0 16px"
  hint-chip:
    backgroundColor: "{colors.subtle}"
    textColor: "{colors.ink}"
    typography: "{typography.body-dense}"
    rounded: "{rounded.pill}"
    height: "44px"
    padding: "0 14px"
  chip-choice:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.ink}"
    typography: "{typography.body}"
    rounded: "{rounded.pill}"
    height: "36px"
    padding: "0 14px"
  chip-choice-selected:
    backgroundColor: "{colors.ink}"
    textColor: "{colors.canvas}"
    typography: "{typography.body}"
    rounded: "{rounded.pill}"
    height: "36px"
    padding: "0 14px"
  card:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.ink}"
    rounded: "{rounded.card}"
    padding: "16px"
  hero-card:
    backgroundColor: "{colors.hero}"
    textColor: "{colors.on-hero}"
    rounded: "{rounded.card}"
    padding: "18px"
  input:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.ink}"
    typography: "{typography.body}"
    rounded: "{rounded.field}"
    padding: "12px"
  nav-tab-selected:
    backgroundColor: "{colors.positive-pill}"
    textColor: "{colors.positive}"
    rounded: "{rounded.pill}"
    width: "56px"
    height: "30px"
  sidebar-row-selected:
    backgroundColor: "{colors.selected-row}"
    textColor: "{colors.ink}"
    typography: "{typography.body-dense}"
    rounded: "{rounded.row}"
    height: "34px"
  pill-positive:
    backgroundColor: "{colors.positive-pill}"
    textColor: "{colors.positive}"
    typography: "{typography.amount-small}"
    rounded: "{rounded.pill}"
    padding: "3px 9px"
  pill-zero:
    backgroundColor: "{colors.zero-pill}"
    textColor: "{colors.muted}"
    typography: "{typography.amount-small}"
    rounded: "{rounded.pill}"
    padding: "3px 9px"
  pill-problem:
    backgroundColor: "{colors.problem-pill}"
    textColor: "{colors.problem}"
    typography: "{typography.amount-small}"
    rounded: "{rounded.pill}"
    padding: "3px 9px"
  review-badge:
    backgroundColor: "{colors.problem-fill}"
    textColor: "{colors.surface}"
    typography: "{typography.badge}"
    rounded: "{rounded.pill}"
    size: "18px"
---

# Design System: Budget

## Overview

**Creative North Star: "The Private Ledger"**

Budget looks like a ledger kept for one person and no one else: warm paper in the day, true black at night, ruled columns, and figures that are always exact. The interface is quiet, exact, and unhurried. It never decorates a dollar amount, never competes with the number the person came to read, and never suggests that money sorting is automatic.

The design is a working surface first. White cards sit on a warm canvas with a single hairline around them; rows are tight enough that a month of Categories fits on a phone, and a wide table at desktop width uses the same columns and the same rhythm. Colour behaves like ink and signal: near-black for text, a deep teal for the one action that matters, orange only when something needs attention. Type does the explaining; there is no iconography doing work that a label could do better.

Depth is tonal, not theatrical. Custom surfaces are flat, separated by fill and a 1 px border, and only transient surfaces — the Mac flow sheet, framework popups — are allowed to lift. The result should feel like a tool that has been used for years: worn-in, legible, and never in the way.

**Key Characteristics:**
- Two first-class themes, light and night, with a value for every role.
- Warm neutral canvas, white surfaces, 1 px hairlines, no decorative shadow.
- IBM Plex Sans for language, IBM Plex Mono with tabular figures for money.
- Dense, scan-first rows with a 48 px minimum touch height.
- Pills for actions, chips, and status; rounded rectangles for containers.
- One accent signal, one problem orange, and quiet tints for everything else.

## Colors

The palette is ink-on-paper by day and signal-on-true-black by night. It carries three jobs: neutral structure, one action accent, and a small semantic set for money states. Every token that changes between themes has a `-night` twin; `problem-on-hero` is the one value shared by both.

### Primary
- **Ledger Teal** (`accent`): the day accent. Primary buttons, the Add affordance, focused fields, and the one action in a flow. It is deep enough to read as ink-green rather than a highlight.
- **Night Signal** (`accent-night`): the night accent. The same roles under the dark theme, shifted to a cool blue that reads on true black without glowing.

### Neutral
- **Warm Paper** (`canvas` / `canvas-night`): the page behind everything. Warm grey-green in the day, absolute black at night.
- **Card White** (`surface` / `surface-night`): every card, field, sheet, and row container sits on this.
- **Hairline** (`hairline` / `hairline-night`): the 1 px border around cards, fields, and the toolbar/sidebar edges.
- **Rule** (`divider` / `divider-night`): the lighter 1 px line between rows inside a card.
- **Subtle** (`subtle` / `subtle-night`): a faint fill for quiet rows and the "Last time" hint chip.
- **Field Line** (`field-line` / `field-line-night`): inner rules and non-control edges; no longer the input border at rest.
- **Outline** (`outline` / `outline-night`): control boundaries — inputs at rest, outlined pills, chip and segmented-track borders, hint-chip borders, and drag handles.
- **Ink** (`ink` / `ink-night`): primary text and icons; also the fill of a selected chip and the primary button in a form header.
- **Soft Ink** (`ink-soft` / `ink-soft-night`): secondary values such as Activity amounts and grouped table figures. Account balances themselves stay ink.
- **Muted** (`muted` / `muted-night`): labels, captions, metadata, and the values that are context rather than content.
- **Warm Hint** (`warm-hint` / `warm-hint-night`): the brown helper line under an Assign batch, warm enough to read as guidance rather than a problem.
- **Disabled** (`disabled-fill` / `disabled-text`, with night twins): a disabled filled button's fill and label. It is an explicit pair, never an opacity wash.

### Semantic
- **Positive** (`positive-pill` / `positive`, with night twins): Available above zero, the selected phone tab, and confirmation states.
- **Zero** (`zero-pill` / `muted`): Available at zero, selected table rows, and the segmented-control track.
- **Selected Row** (`selected-row` / `selected-row-night`): the sidebar's selected fill, one quiet step darker than the zero pill, paired with a 3 px ink rail, ink text and semibold weight.
- **Problem** (`problem`, `problem-pill`, `problem-border`): Overspending, negative Available, account mismatches, and the count of lines still to Review. The orange is deliberately warm and dull, not an error red.
- **Problem Fill** (`problem-fill` / `problem-fill-night`): the Review badge's orange surface, always with card-coloured text. It is separate from the orange-as-text role so a change to one cannot silently move the other.
- **Problem Outline** (`problem-outline` / `problem-outline-night`): the 1 px border on an orange outlined action, such as Cover or Fund in an Assign batch.
- **Hero** (`hero`, `on-hero`, `hero-label`, `hero-accent`, `on-hero-accent`, `problem-on-hero`): the Ready to Assign card only. An inverted ink panel by day, a deep navy by night, with a light accent Assign button.
- **Actor tints** (`actor-mcp-*`, `actor-bank-*`): violet for MCP changes, blue for bank sync in Change History; each is always paired with its own icon and text label.

### Named Rules
**The Signal Rarity Rule.** The accent is a signal, not a surface. It appears on primary actions, the Add affordance, and focused fields; it never becomes a large background. Its rarity is what makes it read.

**The Two Palettes Rule.** A role without a night value is an unfinished role. New colors ship in both themes or they do not ship.

**The Orange Means Problem Rule.** Problem orange is reserved for money that is overspent, negative, mismatched, or waiting on the person. Never use it for emphasis or decoration.

## Typography

**Display Font:** IBM Plex Sans (with sans-serif fallback)
**Body Font:** IBM Plex Sans (with sans-serif fallback)
**Label/Mono Font:** IBM Plex Mono (with monospace fallback), tabular figures only

**Character:** One humanist sans carries every word; one mono carries every figure. The pairing keeps language calm and makes columns of money line up to the cent without a second thought.

### Hierarchy
- **Display** (600, 34 px, 1.1, −0.02em): the Ready to Assign figure and the largest single number on a screen.
- **Headline** (600, 24 px, 1.2): screen and dialog titles.
- **Title** (600, 18 px, 1.25): sheet titles, form headers, and panel headings.
- **Body** (400, 15 px, 1.4): Category names, payees, menu labels, and the reading default.
- **Body Dense** (400, 13 px, 1.35): account rows, table values, supporting copy, and the sidebar.
- **Caption** (400, 12 px, 1.4): dates, account metadata, status lines, and helper text.
- **Label** (400, 11 px, 1.2, 0.08em): column headings, group titles, and field-group labels. Column headings and the hero label are uppercased; group titles are sentence case.
- **Badge** (mono 600, 11 px): the count inside the 18 px Review badge; tabular so a changing count stays centred.
- **Amount** (mono 400, 15 px; small 500, 13 px): every formatted amount, always with tabular figures.
- **Amount Hero** (mono 600, 34 px, −0.02em): the single largest figure, and only that.

### Named Rules
**The Mono Is for Money Rule.** IBM Plex Mono is never the voice of prose, dates, headings, or buttons. It is for amounts and the occasional code-like identifier, always with tabular figures.

**The Ruled Label Rule.** The 11 px tracked label is a column heading, a group title, or a field label — never a sentence. Only column headings and the hero label are uppercased.

**The One Big Number Rule.** A screen may have one hero figure. Assigning a second 30 px number demotes the first and flattens the hierarchy.

## Layout

The spatial model is a single reading column on a phone and a toolbar-plus-sidebar window on a Mac.

On a phone, the page keeps 20 px side padding and 12 px vertical rhythm. The header is one row: the month as the page title (24 px month name, 16 px muted year; a tap opens a month picker, and a sideways swipe on the list moves a month), then New transaction (a + in the accent), Search and Settings. Other budgets are reached from Settings › Switch budget. Under the header sits the slim Ready to Assign bar, then up to two tiles side by side: **short**, on the problem tint, says how many goals are short this month and what they still need (the same Underfunded the Assign screen fills), and **overfunded**, a plain card, says how many Categories hold more than their goal and how much extra that is. A tile with nothing to show isn't there, and one alone takes the full width. Money in a Category without a goal is never counted as overfunded: it is there because the person put it there. One line then heads the list: what the month spent, the goals met and on track, and the name of the one money column, AVAILABLE. Category groups are cards with a 14 px radius; rows inside are separated by a 1 px divider, not by gaps. Interactive rows are at least 48 px tall, 12 px horizontal padding, 8 px vertical padding. A row shows the Category's name and Available pill, a 4 px bar, and a 12 px line with what was spent and the Target's status. The bar stands for what the Category had plus what its goal still lacks this month: spent in the accent colour, funded but not yet spent in the accent at 40 % opacity, and what the goal still lacks left as the empty track. An overspent Category's bar is all problem orange. The line always says the same in words ("Spent $10 of $40", "$40 funded, nothing spent yet", "Nothing funded yet"), so colour is never the only cue, and ends with the Target's status in a few words ("Goal met", "$25 short", "$20 over goal", "On track"), so it fits on one line. A goal with a later date (a By-date goal, or a repeating one that isn't due this month) has two bars, each with its own line under it: the month's share ("$50 of $100 this month"), then the total and its date ("$300 of $1,200 by Jun 1, 2027"). The status sits beside the amount it is about: "short" on the month's line, "On track", "Goal met" and "over goal" on the total's. What was spent, if anything, is a third line. In the month it is due, or once it holds its total, only the total's bar and line are left. The Mac's table says both amounts in words under the status. The Category screen's Target card draws the same bars at 6 px, with what was spent under it and the Target's status in full below that, so the row and the screen never disagree. Assigned is not on the phone's month; the Category screen breaks Available into Carry, Assigned and Activity. Each tile opens a sheet of the same design: a ticked line per Category with its amount, what Ready to Assign becomes, then Cancel and the one button that moves the money ("Assign $65.00", "Move $78.50"). Nothing moves before that button. The overfunded sheet also lists Categories without a goal under their own heading, unticked; when nothing is above a goal, Return extra below the Categories opens it. Add category sits there too. At large text the tiles stack, and the Available moves below the Category name and grows with the text rather than shrinking.

At 900 px wide and 600 px tall the layout switches to the Mac window: a 60 px toolbar on top, a 240 px sidebar on the left, and the section in the remaining area. The sidebar holds every section, then budget accounts with a total, tracking accounts, Add account, and the sync line. Its rows are 34 px (sections) and 32 px (accounts), because a pointer is precise where a finger is not. On Android, where the same window can appear at this width on touch hardware, those rows become 48 px targets with 8 px gaps; the composition does not change. The window honours system insets: the toolbar's card reaches behind the status bar while its controls start below it, and the sidebar and content stop above the gesture bar. The content area keeps 12 px gutters, a 360 px Category panel beside the table when there is room, and a 100/100/112 px Assigned/Activity/Available column set. Below 760 px of content width the panel wraps under the table.

Short flows are routes on a phone and top-anchored sheets on a Mac, capped at 720 px wide, with the sidebar still visible. The Mac flow sheet's bottom corners are rounded at 18 px; a phone bottom sheet that shows a drag handle is rounded at 24 px on top.

Archived Categories stay off the month, its totals and every picker. Once there is one, **Archived (n)** sits after the last group, beside Add category, on the phone and the Mac, and opens the list; the Archived row in Categories & priority opens the same one. A row is the name over a 12 px muted line with its group and the month it was last used. It opens All months with "Archived" after the Category's name: every past month and transaction to read, with transactions still opening, and nothing to assign.

Density is deliberate. The month is meant to fit on screen; rows are compact, metadata is a second smaller line, and whitespace separates groups rather than padding every element. Large text is a first-class case: headers stack, the money line grows with the text, and the Ready to Assign button moves below its amount rather than clipping.

### Named Rules
**The 900 Rule.** Below 900 px wide, or shorter than 600 px tall, it is the phone app. At or above both it is the Mac window. There is no third layout and no fluid in-between.

**The 48 px Row Rule.** Anything a finger taps is at least 48 px tall. Desktop-only rows may be 32–34 px because the pointer is precise; on touch hardware, even inside the window, they stay 48 px.

**The Two-Line Row Rule.** A row that needs metadata puts it on a second line at 12 px, muted; it never widens the row into a second column.

## Elevation & Depth

This system is flat at rest and tonal in depth. Custom surfaces — cards, the hero panel, selected rows, nav and chips — never cast a shadow. Separation comes from a surface fill against the canvas plus a 1 px hairline, and from the ink inversion of the hero card. No `BoxShadow` exists in the app code.

Elevation is reserved for transient framework surfaces. The Mac flow sheet uses a Material elevation of 16 with 18 px bottom corners; framework menus, dialogs, and date pickers keep their platform defaults. A shadow therefore means "this is temporary and above the page", never "this card matters more".

### Named Rules
**The Flat Ledger Rule.** Custom surfaces are flat. If two areas need separating, change the fill or draw a hairline; do not add a shadow.

**The Temporary Lift Rule.** Only surfaces that will disappear — sheets, menus, dialogs — may lift. A persistent card that floats has lost the plot.

## Shapes

The form language is a quiet rectangle with two exceptions. Containers — cards, group cards, panels, the hero — are rounded rectangles from 14 to 16 px with 1 px hairlines. Inputs are 10 px. The Mac sheet is 18 px at the bottom, and a drag-handle sheet is 24 px at the top. Nothing is clipped into a special silhouette; the one clip is `antiAlias` on group cards so their inner rows follow the corner.

Actions, chips, and status are full pills at 999 px. A pill is a thing you press or a state you read, never a container for a paragraph. The segmented control is a 12 px track with a 9 px selected thumb, so it reads as a set of pills without becoming one. Icons are Material outlined or filled at 16–22 px, in the same ink or muted colour as the text beside them; a coloured icon is a semantic badge, not decoration.

### Named Rules
**The Pill Is an Action Rule.** 999 px radius belongs to buttons, chips, tabs, status pills, and count badges. Cards and panels stay rectangles with a human corner.

**The Hairline Rule.** One pixel, one colour, no glow, no double border. If a border needs to be stronger, the fill is wrong.

## Components

### Buttons
- **Shape:** full pill (999 px), no border on filled buttons.
- **Primary:** accent fill with on-accent text, 15 px semibold. Flows use the 48 px pill with 20 px horizontal padding; the Mac toolbar uses the denser 44 px `button-toolbar` with 16 px padding. In a form header the primary is ink instead, so Save reads as the darkest object on the sheet.
- **Hero:** the Ready to Assign Assign button uses `hero-accent` on the ink card, 44 px tall, so it reads as light rather than as a second accent.
- **Hover / Focus:** framework ink response plus the platform focus ring; colour does not change on hover.
- **Disabled:** an explicit disabled fill with disabled text, still a full pill. Never dim the accent with opacity, which would make the label unreadable.
- **Secondary:** outlined pill, white surface, 1 px outline, ink text. Used for Cancel beside a sheet's primary button and for secondary actions, never for the primary action in a flow.

### Chips
- **Style:** 36 px pill with 14 px horizontal padding, 13 px label. Unselected: white on a field line. Selected: ink fill with canvas text.
- **State:** selection is shown by fill inversion, not by a checkmark; the tap target is 48 px even though the pill is 36 px.

### Hint Chips
- **Style:** a 44 px pill with a subtle fill, a 1 px outline border, a 16 px muted icon, and a 13 px label. Its "Last time" chip fills the Review fields in one tap.
- **State:** it is a suggestion, not a selection; it never takes the ink inversion or a checkmark, and tapping it never marks a line Reviewed.

### Cards / Containers
- **Corner Style:** 16 px for the standard card and hero; 14 px for a Category group.
- **Background:** white surface on the warm canvas; the hero card alone uses ink.
- **Shadow Strategy:** none; see Elevation & Depth.
- **Border:** 1 px hairline; rows inside a card use a divider line instead of individual card borders.
- **Internal Padding:** 16 px standard, 18 px for the hero, 12 px horizontal / 10 px vertical for a group header.

### Inputs / Fields
- **Style:** filled white surface, 1 px outline, 10 px radius, 12 px padding, dense by default.
- **Focus:** the border becomes the accent; no glow and no fill change.
- **Error:** the border and helper text become problem orange, with the message naming the fix rather than the failure.
- **Disabled:** a field keeps its surface and uses muted text; a disabled filled button uses the disabled-fill and disabled-text pair. Opacity is never the mechanism.

### Navigation
- **Phone:** an 80 px bottom bar with a top hairline and four tabs: Budget, Review, Accounts, History. The selected icon sits in a 56 × 30 px positive-pill capsule with a 12 px semibold label; unselected tabs are muted. Review carries an 18 px orange count badge that is hidden at zero.
- **Mac:** a 240 px sidebar of every section, then accounts. The selected section row uses the selected-row fill, a 3 px ink rail at its leading edge, ink text and semibold weight; unselected rows are ink with muted icons. Accounts show name and balance, with a negative balance in problem orange. A 60 px toolbar above carries the budget switcher, month, search, New transaction, and Settings.
- **State:** every row has a full-row hit area; hover is the platform ink response; the selected row is the only persistent fill.

### Status Pills
Available is always a pill, never coloured text alone: positive uses the positive pill, zero uses the zero pill and muted text, negative uses the problem pill. The same grammar applies to account mismatch. The Review count is separate: an 18 px orange circle with mono 11 text, hidden at zero.

### Ready to Assign Card
The one inverted surface in the app. Ink fill, 16 px radius, 18 px padding, a 12 px tracked label in hero-label, and the 34 px mono figure in on-hero (problem-on-hero when over-assigned). The Assign button is a light hero-accent pill. The card is the anchor of the Budget month on the Mac. On a phone it is a slim bar instead: 14 px radius, the 11 px tracked label over a 22 px mono figure, and the Assign pill beside them, so the Categories start near the top. Nothing else in the app may invert to ink.

### Segmented Control
A 12 px track on the zero-pill fill with a 1 px outline border, 3 px inset, and equal-width options. The selected option is an ink 9 px-radius thumb with canvas text; selection uses weight and fill, never an underline.

## Do's and Don'ts

### Do:
- **Do** keep both themes complete: add a `-night` value for every colour role you add.
- **Do** use IBM Plex Mono with tabular figures for every amount, including pills and table totals.
- **Do** keep rows at 48 px minimum on touch and use a second 12 px line for metadata.
- **Do** use a 1 px hairline and a fill change to separate surfaces.
- **Do** keep the accent for primary actions, the Add affordance, and focused fields only.
- **Do** use the disabled-fill and disabled-text pair for a disabled filled button, and keep its label readable.
- **Do** let long text wrap to two lines inside a row before truncating it, and use `scaleDown` for a figure that must stay on one line.
- **Do** keep the Ready to Assign card the only ink-inverted surface of its size.

### Don't:
- **Don't** add a `BoxShadow` to a card, panel, chip, nav bar, or row.
- **Don't** use problem orange for emphasis, hover, or decoration.
- **Don't** set prose, dates, or headings in IBM Plex Mono.
- **Don't** put a second 30 px figure on a screen that already has a hero amount.
- **Don't** use a pill as a container for paragraphs or lists.
- **Don't** wash out a disabled control with opacity; use muted text and keep the surface.
- **Don't** introduce a third layout between the phone and the 900 × 600 Mac window.
