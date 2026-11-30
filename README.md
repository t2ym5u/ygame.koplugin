# ygame.koplugin

The game of Y for [KOReader](https://github.com/koreader/koreader).

## Screenshot

![Screenshot](images/ygame.png)

## Rules

Two players take turns placing a stone on an empty cell of the triangle;
Black starts. Connect all three sides with one group of your stones (a
corner cell counts for both of its sides). A full board always has exactly
one winner, so there is no draw.

## Features

- **Three sizes** — 9, 11 or 13 rows
- **Against the computer or a friend**; against the computer, play Black or
  White
- **Three computer levels** — Monte Carlo tree search with RAVE, as in Hex,
  60 / 2 500 / 10 000 playouts capped at 1 to 2.3 seconds; it always takes
  a win in one and blocks one. Measured over 20 games: Medium beat Easy
  19/20, Hard beat Medium 14/20
- **Undo** (takes back the computer's reply with your move), **auto-save**

## Installation

1. Download `ygame.koplugin.zip` from the [latest release](../../releases/latest).
2. Extract it into KOReader's `plugins/` directory.
3. Restart KOReader.
4. Open the menu → **Tools** → **Games** → **Board games** → **Y**.
