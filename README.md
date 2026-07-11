# AWDL Toggle

A macOS menu bar app to toggle the `awdl0` (Apple Wireless Direct Link) network interface off and keep it off until you toggle it back on.

## Why?

AWDL powers AirDrop, AirPlay, and Continuity features. Your Mac has one Wi-Fi radio, and AWDL makes it periodically hop off your normal Wi-Fi channel onto Apple's peer-to-peer channel. This causes latency spikes in real-time traffic — gaming, remote desktop, video calls.

`ifconfig awdl0 down` used to work, but since macOS Ventura, system services re-enable `awdl0` within seconds. This app uses an `AF_ROUTE` socket to watch for that and instantly kills it again.

## Requirements

- macOS 13.0 or later
- Xcode Command Line Tools (or full Xcode)

## Setup

### 1. Build the app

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

Paste this line, replacing `chriscowan` with your actual username:

```
chriscowan ALL=(root) NOPASSWD: /sbin/ifconfig awdl0 down, /sbin/ifconfig awdl0 up
```

Save and exit (in nano: `Ctrl+O`, `Enter`, `Ctrl+X`).

### 3. Launch the app

```bash
open /Applications/AWDLToggle.app
```

A menu bar icon appears:
- 🟢 Green checkmark = AWDL is on (AirDrop/AirPlay work)
- 🔴 Red X = AWDL is off (AirDrop/AirPlay disabled, no latency spikes)

Click the icon to toggle between modes, enable Launch at Login, or quit.

## How It Works

1. **Toggle Off**: Runs `sudo ifconfig awdl0 down` and starts an `AF_ROUTE` socket monitor
2. **Watchdog**: The monitor watches for `RTM_IFINFO` messages from the kernel. The instant macOS re-enables `awdl0` (IFF_UP flag set), it immediately runs `ifconfig awdl0 down` again
3. **Toggle On**: Stops the watchdog and runs `sudo ifconfig awdl0 up`
4. **Quit**: Restores `awdl0` to up before exiting

## Technical Details

- **AF_ROUTE monitoring**: Event-driven, not polling. The kernel notifies the app instantly when any interface changes state. This is the same approach used by [awdlkiller](https://github.com/jamestut/awdlkiller) and [AWDLControl](https://github.com/james-howard/AWDLControl).
- **sudoers rule**: Scopes `NOPASSWD` to exactly two commands: `ifconfig awdl0 down` and `ifconfig awdl0 up`. Nothing else.
- **No privileged helper**: Unlike AWDLControl (which installs a LaunchDaemon), this app uses a sudoers rule for simplicity. The tradeoff is that it won't work if the sudoers file is lost, but it's much simpler to install and uninstall.

## Uninstall

1. Click the menu bar icon → Quit
2. Delete the app: `rm -rf /Applications/AWDLToggle.app`
3. Remove the sudoers rule: `sudo rm /etc/sudoers.d/awdl-toggle`

## License

MIT