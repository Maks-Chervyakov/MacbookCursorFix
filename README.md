# MacbookCursorFix

Experimental macOS menu bar utility for remapping cursor transitions between an external display and a built-in MacBook display.

The app was built to explore percentage-based cursor bridging for mixed-size displays. It is a SwiftPM/AppKit prototype and is not currently recommended as a polished daily-use tool.

## Build

```sh
swift build
```

## Run

```sh
./script/build_and_run.sh
```

The app may request Accessibility permission because it uses CoreGraphics cursor/event APIs.
