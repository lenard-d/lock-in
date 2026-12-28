# Lock In

Lock In gets your Mac ready for a coding exam. Pick your browser and editor once. For each extra app, choose to open it, leave it open, or close it. One switch applies your choices and reopens the apps it closed when you finish.

Use study mode for everyday work. It has its own browser, editor, and app rules, and the editor is optional. It does not touch Tailscale unless you choose otherwise. Without an active session, Lock In always starts in exam mode.

![Lock In showing the exam setup and app rules](docs/lock-in.png)

Lock In shows its plan in a searchable table. Use the plus button to add an app that is closed. Lock In saves your choices for next time. It can disconnect Tailscale for the session and reconnect it afterward. You can quit Lock In during the exam and open it again to restore your apps.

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
