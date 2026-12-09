# Changelog

All notable changes to this project will be documented in this file.

## [1.0.2] - 2026-12-09

### Changed
- Picks up game-common 1.23.0: timers and play time stop while the reader
  sleeps, and a saved game that can no longer be read offers to start a new
  one instead of keeping the game from opening.

## [1.0.1] - 2026-12-09

### Changed
- Picks up game-common 1.22.1: the category table knows the games released
  on 2026-11-30. No change to this game.

## [1.0.0] - 2026-11-30

### Added
- First release: the game of Y on a triangle of 9, 11 or 13 rows, for two
  players or against the computer at three levels (Monte Carlo tree search
  with RAVE, the method hex.koplugin measured and kept; win in one taken,
  loss in one blocked). Undo, auto-save.
- Needs game-common 1.21.0 (hex_grid).
