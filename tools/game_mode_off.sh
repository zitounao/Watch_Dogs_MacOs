#!/bin/zsh
# Turns macOS Game Mode off for eboot.app (the same per-app setting as the menu bar's
# "Turn Off Game Mode"). On battery, Game Mode halved the frame rate (2026-12-07).
# Re-run it if a rebuild or re-registration brings Game Mode back.
cd "${0:A:h}/.."
clang -fobjc-arc -framework Foundation tools/game_mode_pref.m -o /tmp/ps4_game_mode_pref && /tmp/ps4_game_mode_pref "$PWD/eboot.app" set
