# Seaglow

A small macOS app that puts a live panel in the MacBook notch. Seaglow is the light that shimmers on dark water at night, yakamoz in Turkish. Written in Swift and SwiftUI with no external dependencies. On a Turkish Mac it is called "Yakamoz".

![Closed](docs/closed.png)
![Music](docs/music.png)
![Today](docs/today.png)
![Tools](docs/tools.png)
![Which app uses what](docs/apps.png)
![Settings](docs/settings.png)

The screenshots use sample data.

## Features

- **Closed notch:** clock, date, battery and the cover of the current track. Short indicators for volume, brightness, charging, headphones, downloads and finished long jobs. Small marks show when the Mac is kept awake or the microphone is muted.
- **Music:** Spotify and Apple Music controls, cover art, seekable progress bar.
- **Today:** weather for your city, the next 24 hours of your calendar with a join button, timer.
- **File shelf:** drag files in and out, AirDrop.
- **Notes and clipboard:** quick notes, the last 20 copied items (kept in memory only).
- **Tools:** keep awake, dark mode, screenshot, grab text from the screen, color picker, mute mic, lock screen, Shortcuts, and a mirror that keeps your face centered.
- **System:** CPU, GPU, memory, temperature, energy, disk and network. Click a box to see which apps are using it.
- **Device batteries:** connected Bluetooth devices, with separate left, right and case levels for Galaxy Buds.
- **Data counter:** start, pause and reset. Handy on a limited mobile plan.
- **Battery:** charge limit, one-time charge to 100%, Low Power Mode.
- **Keyboard:** Control-Option-N opens and closes the panel from anywhere. When the panel is already open under the pointer, it gives the panel the keyboard. Command-1 to Command-7 or the arrow keys switch tabs, Space plays or pauses on the Music tab, Command-comma opens settings, Escape closes.
- **Settings:** open at login, your own shortcut, open on hover or click, indicators, sounds, Claude tab.
- **Claude Code sessions:** status and token count from local records.

The interface is in Turkish on a Turkish Mac and in English everywhere else.

## Install

You need a MacBook with a notch, Apple Silicon and Apple's Command Line Tools. Xcode is not required. Tested on macOS 27.4 only.

```bash
xcode-select --install   # if the tools are not installed yet
git clone https://github.com/arasitsimsek/seaglow.git
cd seaglow
bash kur.sh
```

The script builds the app, runs the tests, creates `Seaglow.app` and opens it.

To test with the real window and services:

```bash
./Seaglow.app/Contents/MacOS/Seaglow --canli testler
```

This briefly changes the volume, the charge limit and the open at login setting and puts them back. It also downloads 5 MB.

## Permissions

Location, calendar, camera, Bluetooth, automation (Spotify, Music, System Events) and screen recording are requested when you use the feature that needs them. If access is missing, the panel says so and links to the right settings page. The keyboard shortcut needs no permission. The app is not signed with a developer certificate, so macOS may ask again after every build.

## Privacy

Clipboard, notes, camera frames and Claude records never leave your Mac. The app goes online only for weather (Open-Meteo) and cover art (Spotify). The location sent for weather is rounded to about 1 km, and Apple's geocoding service finds the city name. Without location access it uses the last known place, or Istanbul.

## Known limits

- The charge limit, brightness and temperature rely on undocumented Apple interfaces and may break with a macOS update.
- Low Power Mode asks for administrator approval every time.
- Galaxy Buds support has only been tested with the Buds3 Pro.

## About the code

Comments are in English. Type, function and file names are in Turkish, and so is the test output.

| File | What it does |
| --- | --- |
| `Uygulama.swift` | App, window, state, music and main view |
| `Sekmeler.swift` | Today, notes, clipboard and mirror tabs |
| `Araclar.swift` | Tools, app list, devices and Claude tabs |
| `Sistem.swift` | System measurements |
| `Izleme.swift` | Processes, downloads, devices, weather, Claude records |
| `Servisler.swift` | Calendar, timer, clipboard, sound, brightness, camera |
| `Pil.swift`, `Samsung.swift` | Device batteries, Galaxy Buds |
| `PilAyar.swift` | Mac battery settings |
| `VeriSayaci.swift` | Data counter |
| `Ayarlar.swift` | Settings, keyboard shortcut, shared style |
| `Dil.swift` | Interface language |

This is a personal project and is not affiliated with Apple.

## Contributing

Bug reports and pull requests are welcome. In a bug report, include your Mac model, macOS version and the relevant lines of `kurulum.log`. Before you open a pull request, run `bash kur.sh` and check that all tests pass.

## Credits

- Weather data: [Open-Meteo](https://open-meteo.com) (CC BY 4.0)
- Galaxy Buds message format: protocol notes of [GalaxyBudsClient](https://github.com/timschneeb/GalaxyBudsClient)

## License

[MIT](LICENSE)
