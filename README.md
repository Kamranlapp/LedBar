# LedBar

LedBar is a lightweight macOS menu bar app for controlling three LED strips over MQTT. Adjust each strip or all strips together on a 0–12 brightness scale. Incoming MQTT messages keep the controls in sync when brightness changes elsewhere.

## Requirements

- macOS 14 or later
- Xcode with the macOS SDK
- A valid code-signing identity from team `YLAH9S8V4W` for the shared widget container

## Build and launch

Run the included launcher:

```sh
./Launch.command
```

The app bundle is built at `build/LedBar.app` and opened automatically. You can also build without launching it:

```sh
./build.sh
```

## MQTT setup

Open LedBar's settings and configure one MQTT broker, then add the topics for your strips. Assign a topic to each strip. The app publishes brightness values from `0` to `12` and subscribes to those topics to reflect updates received from other devices.

Quick commands can publish a different payload to each selected topic. Set a delay in seconds for each command; zero sends immediately. Clicking a delayed command schedules it using EMQX Delayed Publish, which must be supported by the broker and enabled in settings. A subtle countdown outline appears after the broker acknowledges the scheduled messages.

## Sync settings between Macs

Open the **Sync** tab in settings and select the same iCloud Drive folder on each Mac. LedBar syncs the broker configuration, topics, strip assignments, and quick commands through `LedBar-settings.json`. Use one Mac at a time when editing, since the file contains the complete settings snapshot.

Broker passwords are stored separately in each Mac's Keychain and are not included in the sync file. Enter the password on each Mac that needs to connect to an authenticated broker.

## Privacy

Broker settings and passwords are not bundled with the app or stored in this repository. Passwords are kept in macOS Keychain; optional settings sync contains no password.

## Widgets and Control Center

Add LedBar widgets from the macOS widget gallery. The small Modes widget displays the first four quick commands from settings and honors their configured delays. The medium Brightness widget shows the average and individual strip levels. On macOS 26 or later, Cinema, delayed off, and brightness − / + are also available as separate Control Center controls. LedBar must be running and connected to its MQTT broker.

Cinema publishes `0` to `scrn`, `1` to `wall`, and `2` to `sofa`. Delayed off sends `0` to each configured strip after five minutes using EMQX Delayed Publish, so it requires that option to be enabled and supported by the broker. Once acknowledged by the broker, the scheduled messages do not depend on LedBar remaining open.

The widget and app share a macOS app group. Both must be signed by team `YLAH9S8V4W`; the default build uses the local Developer ID Application identity for that team. Set `CODESIGN_IDENTITY` to another valid identity from the same team if needed. Ad-hoc signing cannot access this shared container. The Xcode project for the widget is checked in; XcodeGen is only needed when regenerating it from `Widget/project.yml`.
