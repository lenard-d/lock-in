# Rast

Rast gets your Mac ready for a coding exam. Pick your browser and editor once. One switch opens them, closes the other apps, and reopens those apps when you finish.

![Rast showing the apps it will keep open, launch, and close](docs/rast.png)

Rast shows its plan before it changes anything. It can disconnect Tailscale for the session and reconnect it afterward. You can quit Rast during the exam and open it again to restore your apps.

## Build

Use macOS 14 or later and Xcode 26 or later. The interface uses Liquid Glass on macOS 26 and later.

```sh
swift test
./build-app.sh
open dist/Rast.app
```

Rast sends normal macOS quit requests and reports apps that stay open. It leaves background services alone. Follow your exam's rules for browser tabs, editor extensions, and other tools.

## License

[MIT](LICENSE)
