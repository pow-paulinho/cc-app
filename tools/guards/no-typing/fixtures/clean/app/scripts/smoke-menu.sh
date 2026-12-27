#!/bin/sh
# The Mac check clicks CC's own menu, and nothing else, with System Events.
osascript -e 'tell application "System Events" to tell process "CCForMac" to click menu bar item 1 of menu bar 2'
osascript -e 'tell application "System Events" to key code 53'
