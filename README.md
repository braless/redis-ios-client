# Redis iOS Client

A native iOS Redis management client built with SwiftUI.

- **App name:** Redis
- **Bundle ID:** `com.oaife.redis`
- **Minimum iOS:** 17.0
- **Built with:** Xcode 26.5 / iOS 26 SDK

## Features

- Connection setup on launch: host, port, optional password, local-network permission
- Database list and `SELECT db` switching
- `SCAN`-based key browsing with `TYPE`, `TTL`, `MEMORY USAGE`
- Automatic grouping of keys containing `:` into a collapsible tree
- Key search and sorting by name (asc/desc), type, or TTL
- Create keys of all Redis types: String, Hash, List, Set, ZSet, Stream
- View and edit key values, rename keys, change TTL, delete keys (single and multi-select)

## Project Structure

```
Redis/
├── App/RedisApp.swift          App entry point
├── Models/
│   ├── RedisModels.swift       Data models
│   └── KeyTreeBuilder.swift    ':' key grouping logic
├── Network/RedisClient.swift   RESP encoder/decoder + Network.framework TCP client
├── Views/
│   ├── ConnectionView.swift    Login / connection setup
│   ├── BrowserView.swift       Database & key browser
│   ├── RedisStore.swift        ViewModel
│   ├── KeyDetailView.swift     Key detail / edit
│   └── CreateKeyView.swift     New key form
└── Resources/Assets.xcassets   App icon, logo, accent color
```

## Build

```bash
open /Users/oaife/Documents/ChatGPT/Redis客户端/Redis.xcodeproj
```

Select the `Redis` scheme and build/run on a device or simulator.

The app requests local network access via `NSLocalNetworkUsageDescription` in `Info.plist`.

## Notes

- Connection passwords are stored in `UserDefaults`; consider Keychain for production use.
- The UI follows the modern iOS 26 Liquid Glass style using the latest SDK available on this machine (Xcode 26.5). To use iOS 27-specific APIs, build with Xcode 27 / iOS 27 SDK.
- Full device build verification on this host is blocked by a missing iOS Simulator runtime (CoreSimulatorService issue); Swift compilation itself passes cleanly with zero warnings.
