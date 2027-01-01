#!/bin/bash
# Installs the app that was built for the tests and photographs its screens.
DEVICE=$1
APP=app.atreides.ios
mkdir -p shots
xcrun simctl bootstatus "$DEVICE"
xcrun simctl install "$DEVICE" build/sim/Build/Products/Debug-iphonesimulator/Atreides.app
python3 ci/sample_books.py "$(xcrun simctl get_app_container "$DEVICE" $APP data)/Documents"
shot() {
  NAME=$1
  shift
  xcrun simctl launch --terminate-running-process "$DEVICE" $APP -welcomed YES "$@"
  sleep 5
  xcrun simctl io "$DEVICE" screenshot "shots/$NAME.png"
}
xcrun simctl ui "$DEVICE" appearance light
xcrun simctl launch "$DEVICE" $APP; sleep 5; xcrun simctl io "$DEVICE" screenshot shots/welcome.png
shot first -tab library
shot epub -open "Treasure Island"
shot pdf -open "A sample PDF"
shot comic -open "Sample Comic"
shot circle-epub -open "Treasure Island" -in_circle YES
shot circle-comic -open "Sample Comic" -in_circle YES
for LOOK in light dark; do
  xcrun simctl ui "$DEVICE" appearance $LOOK
  for TAB in today library updates discover you; do shot "$LOOK-$TAB" -tab $TAB; done
  shot "$LOOK-circle" -tab library -library_circle YES
  for SCREEN in settings backup statistics paper extensions tracking "Treasure Island"; do shot "$LOOK-${SCREEN// /-}" -show "$SCREEN"; done
done
