# jmux brand and design system

Live page: https://jmux.jaybulb.com/brand/ (source: `site/brand/index.html`).

## Files
| | |
|---|---|
| `site/brand/icon.svg` | The mark, vector. Same geometry as `scripts/icon.swift`, which draws the app icon. |
| `site/brand/icon-1024.png` | The mark, 1024 px PNG. |
| `site/tokens.css` | Web tokens: colour (light and dark), type, spacing, radii, motion, plus the app's values as `--app-*`. |
| `site/site.css` | Web components built only from tokens. |
| `Sources/jmux/PaneView.swift` (`Theme`) | App tokens: background, sidebar, accent, ring, 16-colour palette, font. Ghostty config overrides them. |

## Mark
Graphite tile, sidebar rail, white j. The j's dot is the blue attention ring. Clear space: a quarter of the tile. Never recolour, outline, or use the j alone.

## Colour
Black, white, cool greys, one blue (`#0071e3` light, `#2997ff` dark; the app uses the system accent). Blue means "needs you". Green only for live things (ports, open PRs). No beige; purple only for merged PRs.

## Type
System font only. Display 64/600, headline 40/600, intro 21, body 17, footnote 12. App sidebar 13/600, terminal SF Mono 13.

## Spacing and radii
4 point grid: 4, 8, 12, 16, 24, 32, 48, 64, 96, 128. App radii 6, 8, 12. Web cards 28, pills fully round.

## Components
Workspace row, pane header + ring, command palette, toolbar. Anatomy on the live page.

## Voice
Short declarative lines, periods on headlines, keys as symbols (⇧⌘P). No em dashes, emoji or hype words. It's for the Macs cmux can't run on, not a cmux replacement.
