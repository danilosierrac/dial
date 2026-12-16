# Dial

A tiny, unofficial menu bar player for [NTS Radio](https://www.nts.live).

<img src="docs/screenshot.png" width="300" alt="Dial's menu bar panel: two live channels and the Infinite Mixtapes">

- Both live channels, with what's on, where it's from, and a 1px line for how far in the show is
- All of the Infinite Mixtapes, folded behind a `+`
- Click a row to play, click again to stop
- Play/pause from your keyboard's media keys and Control Center
- Follows light and dark mode
- One Swift file, no dependencies

## Build

Needs macOS 14+ and Xcode (or the Command Line Tools).

```sh
git clone https://github.com/danilosierrac/dial.git
cd dial
./build.sh
open Dial.app
```

Drag `Dial.app` into Applications to keep it. Right-click anywhere on the panel for *Open at Login*, *Refresh* and *Quit*; ⌘R and ⌘Q work too.

## Icon

The app ships with a simple bars icon and shows "NTS" in the menu bar. To use your own mark, drop an SVG at `Icon/nts-logo.svg` and rebuild. It becomes both the app and the menu bar icon. That path is git-ignored, so it stays on your machine.

## Notes

Dial is a fan project. It is not made by or affiliated with NTS. It plays NTS's public streams and reads their public schedule API; all shows, artwork and names belong to NTS and their artists. If you like it, [support NTS](https://www.nts.live/supporters).

## License

MIT
