# AWDL Toggle

A macOS menu bar app to toggle the `awdl0` (Apple Wireless Direct Link) network interface off and keep it off until you toggle it back on.

## Why?

AWDL powers AirDrop, AirPlay, and Continuity features. Your Mac has one Wi-Fi radio, and AWDL makes it periodically hop off your normal Wi-Fi channel onto Apple's peer-to-peer channel. This causes latency spikes in real-time traffic — gaming, remote desktop, video calls.

`ifconfig awdl0 down` used to work, but since macOS Ventura, system services re-enable `awdl0` within seconds. This app uses an `AF_ROUTE` socket to watch for that and instantly kills it again.

## Requirements

- macOS 13.0 or later, Apple silicon (the build targets arm64)
- Xcode Command Line Tools, only if you build from source

## Setup

### 1. Install the app

**Download (recommended):** grab `AWDLToggle.zip` from the [latest release](https://github.com/pr-purgatory/awdl0-toggle/releases/latest), unzip it, and move `AWDLToggle.app` to `/Applications`. Release builds are signed with a Developer ID certificate and notarized by Apple, so Gatekeeper opens them without any warnings.

**Or build from source:**

```bash
cd awdl0-toggle
make install
```

This compiles the Swift sources, creates the `.app` bundle, ad-hoc signs it, and copies it to `/Applications`.

### 2. Set up the sudoers rule

The app needs root privileges to run `ifconfig awdl0 down/up`. Instead of prompting for a password every time, we use a sudoers rule that allows **only** these two specific commands without a password:

```bash
sudo visudo -f /etc/sudoers.d/awdl-toggle
```

Paste this line, replacing `yourusername` with your macOS short username (run `whoami` if you're not sure):

```
yourusername ALL=(root) NOPASSWD: /sbin/ifconfig awdl0 down, /sbin/ifconfig awdl0 up
```

Save and exit (in nano: `Ctrl+O`, `Enter`, `Ctrl+X`).

### 3. Launch the app

```bash
open /Applications/AWDLToggle.app
```

An antenna icon appears in the menu bar:
- Antenna with radio waves (`antenna.radiowaves.left.and.right`) = AWDL is on (AirDrop/AirPlay work)
- Antenna with a slash through it = AWDL is off (AirDrop/AirPlay disabled, no latency spikes)

Click the icon to:
- **Turn AWDL Off / On** manually
- **Auto-Off When → Moonlight Running**: automatically turn AWDL off while [Moonlight](https://moonlight-stream.org) is running and back on when it quits (see below)
- See the live status of `awdl0`, the watchdog, and auto-off
- Enable **Launch at Login**, or **Quit**

### Auto-off while Moonlight is running

If you game-stream with Moonlight, enable **Auto-Off When → Moonlight Running**. The app checks every 2 seconds whether `/Applications/Moonlight.app` is running:

- When Moonlight starts, AWDL is turned off and the watchdog keeps it down.
- When Moonlight quits, AWDL is turned back on, unless you turned it off yourself (a manual toggle overrides auto-off).

Setting auto-off back to **Off** stops the monitor and restores AWDL if auto-off had turned it off.

## How It Works

1. **Toggle Off**: Runs `sudo ifconfig awdl0 down` and starts an `AF_ROUTE` socket monitor
2. **Watchdog**: The monitor watches for `RTM_IFINFO` messages from the kernel. The instant macOS re-enables `awdl0` (IFF_UP flag set), it immediately runs `ifconfig awdl0 down` again
3. **Toggle On**: Stops the watchdog and runs `sudo ifconfig awdl0 up`
4. **Auto-off**: When enabled, a lightweight 2-second poll checks whether Moonlight is running and toggles AWDL off/on to match
5. **Quit**: Restores `awdl0` to up before exiting

## Technical Details

- **AF_ROUTE monitoring**: Event-driven, not polling. The kernel notifies the app instantly when any interface changes state. This is the same approach used by [awdlkiller](https://github.com/jamestut/awdlkiller) and [AWDLControl](https://github.com/james-howard/AWDLControl).
- **sudoers rule**: Scopes `NOPASSWD` to exactly two commands: `ifconfig awdl0 down` and `ifconfig awdl0 up`. Nothing else.
- **No privileged helper**: Unlike AWDLControl (which installs a LaunchDaemon), this app uses a sudoers rule for simplicity. The tradeoff is that it won't work if the sudoers file is lost, but it's much simpler to install and uninstall.

## Releases

Every push to `main` runs the GitHub Actions workflow in `.github/workflows/build.yml`. It bumps the patch version from the latest `v*` tag (or uses the tag itself when a tag is pushed), writes that version into the app's `Info.plist`, signs the app with a Developer ID certificate, notarizes and staples it, and publishes `AWDLToggle.zip` as a GitHub Release.

## Uninstall

1. Click the menu bar icon → Quit
2. Delete the app: `rm -rf /Applications/AWDLToggle.app`
3. Remove the sudoers rule: `sudo rm /etc/sudoers.d/awdl-toggle`

## License

MIT