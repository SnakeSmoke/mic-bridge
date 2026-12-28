# Mic Bridge

Use your Mac's microphone on another Mac that you control with Screen Sharing.

macOS Screen Sharing sends you the other Mac's sound, but not your voice the other way. With Mic
Bridge, voice calls, dictation and voice assistants on the other Mac hear you as if you sat there.

There is nothing to start. While Screen Sharing is open, a menu bar app keeps the other Mac connected
and makes "Mic Bridge" its default microphone. When an app over there starts listening, your
microphone turns on, and it turns off again when that app stops.

<img src="docs/menu.png" width="722" alt="The Mic Bridge menu in two states. Left, an outlined microphone: Ready, turns on when the other Mac listens. Right, a filled microphone: On, the other Mac hears you.">

- **Turn it off:** menu bar icon > Share This Mac's Microphone.
- **Start with the Mac:** menu bar icon > Open at Login.
- The app uses whichever microphone is your Mac's default input, also when it changes.

## Know before you install

- **Any app on the other Mac can turn your microphone on** while Screen Sharing is open and sharing is
  on. macOS shows its orange dot whenever that happens. Only connect to Macs you trust.
- **It installs an audio driver on the other Mac**, which needs an administrator password there and
  briefly restarts that Mac's sound.
- **It is young**, and parts of it have only been tried on one pair of Macs. See
  [What has been tested](#what-has-been-tested).
- Homebrew builds it on your Mac. The app and driver are signed for local use only, not notarized by
  Apple.

## Install

You need macOS 13 or later on both Macs, and [Homebrew](https://brew.sh) on yours. If you use Claude or
another AI agent, it can help you: see [Install with a prompt](#install-with-a-prompt).

1. On the other Mac, turn on Remote Login in System Settings > General > Sharing.
2. On your Mac:

       brew install snakesmoke/tap/mic-bridge
       mic-bridge setup <user>@<host>

3. Allow the microphone when Mic Bridge asks.

With Tailscale on both Macs, use the Tailscale address as `<host>` and it works from any network.

The app signs in to the other Mac with your SSH key. If you don't have one, setup creates one without a
passphrase in `~/.ssh`, and it adds the key to the other Mac. It asks for your password there, once to
add the key and once to install the driver.

To upgrade, run setup again so that both Macs get the new version. It remembers the other Mac, but
macOS asks you to allow the microphone again:

    brew upgrade mic-bridge
    mic-bridge setup

Without Homebrew, get the source and run `./build.sh`, then `bin/mic-bridge setup <user>@<host>`. That
needs the Xcode command line tools (`xcode-select --install`).

### Install with a prompt

Paste this into an AI agent that can run commands on your Mac, such as Claude Code:

```text
Help me install Mic Bridge. It lets apps on another Mac use this Mac's microphone while I
control that Mac with Screen Sharing. This is the Mac I sit at, not the one I control.

Read https://github.com/SnakeSmoke/mic-bridge#readme first. Then take me through these
steps, one at a time:

1. Tell me in a few plain sentences what gets installed or changed on each Mac, including the
   SSH key, and what "Know before you install" says. Wait for my OK before you install
   anything.
2. Check that this Mac has macOS 13 or later and Homebrew. If Homebrew is missing, tell me
   how to install it from https://brew.sh and wait until I have.
3. Ask me for the other Mac's address, my user name there, and whether that user is an
   administrator and the Mac has macOS 13 or later. Ask me to turn on Remote Login there, in
   System Settings > General > Sharing.
4. Run: brew install snakesmoke/tap/mic-bridge
5. Give me this command with my details filled in, to run myself in the Terminal app:
   mic-bridge setup <user>@<host>
   It can ask for my password on the other Mac twice. Never ask me to tell you a password.
6. Ask me to allow the microphone when macOS asks, and to open Screen Sharing to the other
   Mac. Then run this. The last line should end with "ready", which means they are connected:
   /usr/bin/log show --last 10m --style compact --predicate 'subsystem == "local.mic-bridge"'
7. Ask me to try dictation or a voice call on the other Mac, to check that it hears me.

If a step fails, show me the error and tell me what you think is wrong before you change
anything.
```

## How it works

<img src="docs/how-it-works.svg" width="960" alt="Your microphone goes to Mic Bridge.app on your Mac, over ssh to the receiver on the other Mac, into the virtual microphone and on to any app. When an app starts listening, the other Mac asks yours to turn the microphone on.">

`MicBridge.driver` is a virtual microphone that takes audio directly. With a loopback device such as
BlackHole the audio has to be played on the other Mac, and Screen Sharing sends everything that is
played back to you, so you would hear yourself.

| Folder | What it is |
| --- | --- |
| `Sources/MicBridgeApp` | The menu bar app: connects, and records while it is asked to |
| `Sources/MicBridgeCore` | The ssh connection and shared audio helpers |
| `Sources/micbridge` | The receiver that runs on the other Mac |
| `Sources/MicBridgeDriver` | The virtual microphone, a Core Audio driver in C |
| `bin/mic-bridge` | The setup command |

Run the tests with `swift test` and `Tests/setup-test.sh`.

## When something is wrong

The top line of the menu says what the app is doing, or what went wrong. For the history:

    /usr/bin/log show --last 1h --predicate 'subsystem == "local.mic-bridge"'

## What has been tested

Works, on one pair of Apple silicon Macs with macOS 15.5 on the near side and macOS 27.0 on the other:

- Installing with Homebrew.
- Running `mic-bridge setup` again on a pair that was already set up, which is what an upgrade does.
- Talking to an app on the other Mac, without hearing yourself.

## Alternatives

[Telemic](https://github.com/peakviber/telemic) solves the same problem, also free and MIT licensed. It
has a signed app to download, pairs with a QR code, and can use a phone or any browser as the microphone.
Choose it if you want something polished and both Macs run macOS 26 or later.

Mic Bridge is smaller and does less. What it does differently: it connects by itself while Screen
Sharing is open, your microphone is on only while an app on the other Mac listens, it needs nothing but
ssh between the two Macs, and it is built for macOS 13 and later.

## Uninstall

    mic-bridge remove
    brew uninstall mic-bridge

The first command removes Mic Bridge from both Macs, except the SSH key.

## License

[MIT](LICENSE)
