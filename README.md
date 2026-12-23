# Lumi

**English** · [Deutsch](README.de.md)

A native iPhone app for [Govee](https://www.govee.com) lights. Lumi talks to your lamps directly over Wi-Fi, so they react right away, and it
understands sentences the way you would actually say them. Every room is a small illustrated scene whose residents wake up
when the light goes on.

<p align="center">
  <img src="docs/screenshots/home.png" width="24%" alt="Home screen with three illustrated rooms, two of them lit">
  <img src="docs/screenshots/room.png" width="24%" alt="Room view with brightness slider, color wheel and white tone">
  <img src="docs/screenshots/voice.png" width="24%" alt="Trying out a spoken sentence that controls two rooms at once">
  <img src="docs/screenshots/widget.png" width="24%" alt="Home Screen widget with one tile per room">
</p>

> The app and its Siri phrases are in German for now. The code comments are too.

## Features

- **Fast local control.** Uses Govee's official LAN API when a lamp supports it and falls back to the Govee cloud on its own,
  for example when you are not at home.
- **Rooms and multi-bulb lamps.** Group several bulbs into one lamp, and lamps into rooms.
- **Natural language.** "Living room red and kitchen off", "everything off except the bedroom", "it's too bright in here",
  "a bit more blue", "what's still on?" A rule-based parser handles everyday sentences. Anything it does not know goes to Apple's on-device
  language model, if the iPhone has one.
- **Siri, widgets and Control Center.** Switch rooms from the Home Screen, the Lock Screen or by voice.
- **Wake-up light and sleep timer.** The light changes in many tiny steps: warm yellow rising evenly to a chosen level (10 % by
  default) in the morning: a floor lamp with addressable segments leads alone, filling up slowly from the bottom, and the
  other lamps join bulb by bulb towards the end; at night the light goes down to 1 %. It can follow the alarms in Apple's Clock app through a shortcut. The steps are handed to iOS in advance and
  run while the phone is locked. Switching a lamp yourself always wins.
- **Coffee before the alarm.** A smart plug from Apple Home switches on a few minutes before the wake-up light and off again later. The schedule lives on your Home hub, so it runs without the iPhone.
- **Two iPhones.** Hand the setup over once by AirDrop; a shared iCloud Drive folder you pick in Settings then keeps rooms, names and moods in sync on both phones, no paid developer account needed. While the app is open it polls the lamps over Wi-Fi every few seconds, so sliders and colours follow what the other person does.
- **Scenes and Govee effects.** Eight built-in moods that adapt to the room and to bright ceiling lights, plus the effects your lamps offer. Long-press any mood to decide per lamp what it does: off, its own colour and brightness, or the default. Your own moods ("dinner time") work the same way, so only the lamp over the table comes on. The room illustration joins in: the TV flickers on movie night, candles and fairy lights appear for "cozy", hearts rise for "romantic".
- **Apple Home lights and plugs.** Lamps that live in Apple Home, for example Govee bulbs paired through Matter, work like any Govee
  lamp: on/off, brightness, colour and white tone, in rooms, moods, widgets and Siri. Commands go straight to the Home hub, and
  Lumi listens to HomeKit notifications, so a change made in the Home app or by Siri shows up within seconds while the app is
  open. A bulb that is also in the Govee account is linked to its twin: Apple Home for control and live state, Govee for the
  wake-up light, segments and effects. Lumi can also publish its moods as Apple Home scenes ("Wohnzimmer Filmabend"), so Siri
  and Home automations can trigger them without naming the app. Lumi can also set up the automations itself: movie night when
  the TV turns on after sunset, everything off when the last person leaves, hallway light when the first one comes home in the
  dark. Outlets from Apple Home can join a room as well.
- **Playful details.** Snow in winter, a Christmas tree in December, a pet of your choice, and a heart button that makes a lamp
  pulse pink for someone you love.

An Apple Watch app is included but still experimental.

## Privacy

There is no Lumi server, no account and no tracking. The Govee API key stays in the iOS keychain. Lumi only talks to your lamps, to the
Govee API and, if you allow it, to Apple Home. The diagnostic log stays on the phone and never contains the key.

## Getting started

You need a Mac with a recent Xcode (Lumi is built with Xcode 27), an iPhone with iOS 18 or later, and at least one Govee light that is connected to Wi-Fi.

1. Request an API key in the Govee Home app: Settings → *Apply for API Key*.
2. Clone the repository and open `Lumi.xcodeproj`.
3. In `project.yml`, set `LUMI_BUNDLE_ID` and `DEVELOPMENT_TEAM` to your own values and run [`xcodegen`](https://github.com/yonaskolb/XcodeGen).
4. Select your iPhone and press Run. A free Apple ID works, but the app then has to be reinstalled every 7 days.
5. Enter the API key in the app. You can also explore Lumi with sample lamps first.

For fast local control, switch on *LAN Control* for each lamp in the Govee Home app, then tap *Schnell im WLAN* in Lumi's settings.
The lamps only support 2.4 GHz Wi-Fi. Your iPhone can stay on 5 GHz as long as both bands belong to the same home network.

The [German guide](README.de.md) covers everything in more detail, including Siri phrases, a second iPhone and Apple Home.

## How it works

| Part | What it does |
| --- | --- |
| [`Shared/LightQueue.swift`](Shared/LightQueue.swift) | One queue per bulb. Only one command is in flight, and the latest wish wins. |
| [`Shared/GoveeLAN.swift`](Shared/GoveeLAN.swift) | Local control over UDP: discovery, confirmation, retries and fallback. |
| [`Shared/GoveeClient.swift`](Shared/GoveeClient.swift) | Client for the official Govee cloud API. |
| [`Shared/CommandParser.swift`](Shared/CommandParser.swift) | Turns spoken German into commands. |
| [`App/AppleHome.swift`](App/AppleHome.swift) | Lamps and plugs from Apple Home: reads, writes and listens to HomeKit; [`Shared/HomeKitLight.swift`](Shared/HomeKitLight.swift) maps commands to hue, saturation and mired. |
| [`Shared/Fade.swift`](Shared/Fade.swift) | The curves for falling asleep and waking up, matched to how the eye sees brightness. |
| [`Shared/WakeUp.swift`](Shared/WakeUp.swift) | Plans sunrises as background transfers that iOS sends by itself. |
| [`Shared/RoomScene.swift`](Shared/RoomScene.swift) | Draws the rooms and characters in code, without image files. |

`App` holds the interface, `Widgets` the widgets, `Watch` the watch app and `Tests` the tests. Lumi is written in Swift 6 and SwiftUI and has no
third-party dependencies.

Run the tests with:

```bash
xcodebuild test -project Lumi.xcodeproj -scheme Lumi -destination 'platform=iOS Simulator,name=iPhone 17'
```

## Contributing

Bug reports and ideas are welcome. Helpful next steps would be an English translation, support for more Govee models and
testing with other lamps. Please leave API keys and device IDs out of issues and logs.

## About

Lumi started as a private app for two people and one flat. It is built with the help of
[Claude Code](https://claude.com/claude-code). Lumi is not affiliated with Govee or Apple.

## License

[MIT](LICENSE)
