# SimpleRDP

SimpleRDP is a lightweight macOS Remote Desktop (RDP) client built with SwiftUI and AppKit. It's built on [RDPKit](https://github.com/steelbrain/RDPKit), a pure-Swift RDP client library for Apple platforms created by [SteelBrain](https://github.com/steelbrain).

## Features

The app is stripped down (on purpose!) and doesn't provide an exhaustive set of options. However, it provides:

- **Saved connections and Keychain storage:** Store host profiles locally and save passwords in your macOS login Keychain after sign-in. 
- **Untrusted certificate handling:** Verify server certificates against macOS trust by default, or opt in per connection to accept self-signed certificates.
- **Automatic display scaling:** Match the remote desktop resolution and Retina scale factor to the session window automatically when the server supports RDP Display Control.
- **Clipboard, audio, and keyboard:** Share text and files through the macOS pasteboard, play remote audio, and toggle Mac keyboard layout mapping from either the connection form or the session toolbar.
- **Full-screen focus:** Enter native macOS full screen to hide the titlebar, toolbar, and menu bar.

## Requirements

- macOS 14.0 or later
- Xcode 16 or later (Swift 6.0)
- A local checkout of [RDPKit](https://github.com/steelbrain/RDPKit) in a sibling directory (`../RDPKit`)
- Optional: [XcodeGen](https://github.com/yonaskolb/XcodeGen) to regenerate the Xcode project from `project.yml`, and [SwiftLint](https://github.com/realm/SwiftLint) for linting

## Getting Started

Place this repository next to a local checkout of `RDPKit`:

```sh
parent-folder/
├── RDPKit/
└── SimpleRDP/
```

Open the Xcode project to build and run the macOS app bundle:

```sh
open SimpleRDP.xcodeproj
```

You can also build and run directly with Swift Package Manager:

```sh
swift run SimpleRDP
```

## Development

Run the unit test suite from Xcode (`⌘U`) or the command line:

```sh
swift test
```

Run SwiftLint against the project configuration:

```sh
swiftlint lint --strict
```

If you add or move files and want to regenerate the Xcode project from `project.yml`:

```sh
xcodegen generate
```
