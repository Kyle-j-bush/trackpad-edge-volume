# Trackpad Edge Volume

A menu bar app that turns a MacBook's trackpad into a control pad. Hold **Right Command** and:

| Where | What it does |
| --- | --- |
| Right edge | Slide to change the volume |
| Left edge | Slide to change the built-in display's brightness |
| Top edge | Slide to highlight one of five buttons, then lift to choose it. Slide down to cancel |
| Bottom edge | Slide left or right, then lift, to seek in QuickTime Player or Spotify |
| Center | Draw a circle to open Mission Control |

The pointer stays still while Right Command is held. Slide slowly for finer volume or brightness changes and quickly for bigger changes. The trackpad clicks as you move between buttons or change a level. Use **Mark Current Volume** in the menu to feel a stronger tick at your listening level, or turn all ticks off with **Haptic Ticks**.

The top strip shows the current layout. **Finder** has folder shortcuts, **Spotify** has track and 15-second controls, and **QuickTime** has playback controls. Other apps use **Default**. In **Settings…**, choose a layout and click **Customize buttons…**, or turn off **Switch by app** to always use your Default buttons.

There's also a **Volume only** mode, where one edge changes the volume without holding a key.

## Build

You need the Xcode Command Line Tools with the macOS 26 SDK or later. The full Xcode app isn't required.

```sh
./build-app
open "build/Trackpad Edge Volume.app"
```

New installs start in Volume only mode. Switch to **Control pad** in Settings.

It has only been tested on one Apple silicon MacBook running macOS 27.3. There's no prebuilt download.

## Permissions

The only permission it asks for is Automation, so it can control QuickTime Player and Spotify. macOS asks for each one separately, and everything else works without them.

It doesn't ask for System & App Protection Override (called Accessibility in older versions of macOS). macOS only shows its own volume display for volume key presses, and an app needs that permission to send them, so this app shows its own popup instead.

Play / Pause and seeking go to QuickTime Player when it's in front, and otherwise to Spotify if it's open.

## Private Apple features

Reading the trackpad, playing its clicks and setting the brightness use private macOS frameworks. A macOS update could break them, and they rule out the Mac App Store. The app makes no network requests.

## Tests

```sh
./run-tests
```

This checks the gesture recognition with simulated touches. `./build-probe` builds a small app that shows whether raw trackpad input is reaching apps on your Mac, without changing any settings.
