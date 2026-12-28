# Lock In

Lock In gets your Mac ready for a coding exam. Pick your browser and editor once. For each extra app, choose to open it, leave it open, or close it. One switch applies your choices and reopens the apps it closed when you finish.

![Lock In showing the exam setup and app rules](docs/lock-in.png)

Lock In shows its plan in a searchable table. Use the plus button to add an app that is closed. Lock In saves your choices for next time. It can disconnect Tailscale for the session and reconnect it afterward. After you switch it on, it lists apps that are still open, for example because of an unsaved document, and can ask them to quit again. You can quit Lock In during the exam and open it again to restore your apps.

## Build

Use macOS 14 or later and Xcode 26 or later.

```sh
swift test
./build-app.sh
open "dist/Lock In.app"
```

Lock In sends normal macOS quit requests and reports apps that stay open. It leaves background services alone. Follow your exam's rules for browser tabs, editor extensions, and other tools.

## License

[MIT](LICENSE)
