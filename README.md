# Rast

Rast gets your Mac ready for a coding exam. Pick your browser and editor once. For each extra app, choose to open it, leave it open, or close it. One switch applies your choices and reopens the apps it closed when you finish.

![Rast showing the apps it will keep open, launch, and close](docs/rast.png)

Rast shows its plan in a searchable table. Use the plus button to add an app that is closed. Rast saves your choices for next time. It can disconnect Tailscale for the session and reconnect it afterward. You can quit Rast during the exam and open it again to restore your apps.

## Build

Use macOS 14 or later and Xcode 26 or later.

```sh
swift test
./build-app.sh
open dist/Rast.app
```

Rast sends normal macOS quit requests and reports apps that stay open. It leaves background services alone. Follow your exam's rules for browser tabs, editor extensions, and other tools.

## License

[MIT](LICENSE)
