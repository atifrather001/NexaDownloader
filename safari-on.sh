#!/bin/bash
# safari-on.sh
# Turns Safari's "Allow unsigned extensions" setting back on, so the
# NexaDownloader extension reappears. Safari switches it off whenever it quits.
# Run it after opening Safari. You type your password in Safari's own prompt;
# this script never sees it.
#
# Usage: bash safari-on.sh
set -euo pipefail

if [ "$(osascript -e 'tell application "System Events" to get UI elements enabled')" != "true" ]; then
  echo "This needs permission to click in Safari for you (once per Mac):"
  echo "  1. In the window that opens, turn on the app you ran this from (usually Terminal)."
  echo "     If it isn't listed, click + and choose it from Applications > Utilities."
  echo "  2. Run this script again."
  open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
  exit 1
fi

open -a Safari
echo "Opening Safari's settings. Type your Mac password when Safari asks..."

osascript <<'APPLESCRIPT'
on settingsWindow()
  tell application "System Events" to tell process "Safari"
    repeat with w in windows
      try
        if exists button "Advanced" of toolbar 1 of w then return contents of w
      end try
    end repeat
  end tell
  return missing value
end settingsWindow

on findCheckbox(label)
  repeat 20 times
    set w to settingsWindow()
    if w is not missing value then
      tell application "System Events"
        repeat with e in (entire contents of w)
          try
            if class of e is checkbox and name of e contains label then return contents of e
          end try
        end repeat
      end tell
    end if
    delay 0.25
  end repeat
  error "Could not find \"" & label & "\" in Safari's settings. Turn it on by hand in Safari > Settings > Developer."
end findCheckbox

tell application "System Events"
  repeat 40 times
    if exists menu bar 1 of process "Safari" then exit repeat
    delay 0.25
  end repeat
  tell process "Safari"
    set frontmost to true
    click (first menu item of menu 1 of menu bar item "Safari" of menu bar 1 whose name starts with "Settings")
  end tell
end tell

set w to missing value
repeat 40 times
  set w to settingsWindow()
  if w is not missing value then exit repeat
  delay 0.25
end repeat
if w is missing value then error "Safari's settings did not open."

tell application "System Events" to set hasDeveloperTab to exists button "Developer" of toolbar 1 of w
if not hasDeveloperTab then
  tell application "System Events" to click button "Advanced" of toolbar 1 of w
  set box to findCheckbox("web developers")
  tell application "System Events"
    if value of box is 0 then click box
  end tell
  delay 0.5
  set w to settingsWindow()
end if

tell application "System Events" to click button "Developer" of toolbar 1 of w
set box to findCheckbox("unsigned extensions")
tell application "System Events" to set isOn to (value of box is 1)
if not isOn then
  -- The click may not return until the password prompt is answered.
  try
    with timeout of 3 seconds
      tell application "System Events" to click box
    end timeout
  end try
  repeat 120 times
    delay 1
    try
      tell application "System Events" to set isOn to (value of box is 1)
    end try
    if isOn then exit repeat
  end repeat
  if not isOn then error "The setting is still off. Run this again and enter your password when Safari asks."
end if

tell application "System Events" to click button "Extensions" of toolbar 1 of settingsWindow()
APPLESCRIPT

echo "Done. Check that NexaDownloader is ticked, then reload your video page."
