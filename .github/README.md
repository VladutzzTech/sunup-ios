<p align="center"><img src="../ios/sunup/docs/icon.png" width="128" alt="Sunup's icon: a square sun rising over water"></p>

# Sunup

Sunup plays Minecraft: Java Edition 26.4.1 on iPhone. It is a small Swift app around
[Horizon](https://github.com/horizon-rust/horizon), a rewrite of Java Edition in Rust that draws with Metal and
needs no Java on the phone. This fork holds Horizon as it was on 28 December 2026, and adds Sunup in
[`ios/sunup`](../ios/sunup): the start screen, the Microsoft sign-in, add-ons, settings and the build for a real device. Horizon's own
README is [here](../README.md).

![The start screen: a block landscape before sunrise, with a button to sign in and play, and a glass tab bar with Home, Add-ons, Settings and Search](../ios/sunup/docs/start-screen.png)

The sun on the start screen rises as you get closer to playing. The tab bar and buttons are Liquid Glass on iOS 26 and
later. Older versions get the system's plain ones, which are untested.

> **You bring your own Minecraft.** Sunup contains none of Mojang's files, and it only starts for a Microsoft
> account that owns Java Edition.

> **You need [SideInstaller](https://github.com/FrizzleM/SideInstaller) or [SideStore](https://sidestore.io)** to
> install Sunup and its updates. See [how to get it](#get-it-without-building).

## Add-ons and settings

![The Add-ons tab, listing resource packs from Modrinth](../ios/sunup/docs/add-ons.png)

**Add-ons** searches [Modrinth](https://modrinth.com) for what is made for 26.4.1:

- **Mods:** Horizon can't run Java code. Sunup converts the blocks, items and recipes it can, says what is left out,
  and refuses a mod when nothing would work. Most popular mods, such as Sodium, are refused.
- **Resource packs** are turned on when you download them.
- **Shaders** are experimental on iPhone, and off until you turn them on.
- **Data packs** go into the world you pick. Horizon runs only part of what some of them do.

Removing a mod also removes its blocks from your worlds, so try mods in a new world.

**Settings** has the frame rate, the resolution, the touch controls, the storage the game uses, and the logs. The frame
rate and resolution open up after the first start, once the game has picked what suits your device.

## Status

Early. It has been run on one device, an iPhone 17 with iOS 27.0:

- The game reaches its menu in about 12 seconds, and a new single-player world loads, plays and saves.
- **The sign-in** has worked for two people with Sunup's own client ID. Your own build needs your own approved client ID.
- **Install game** was tested in the simulator only.
- **Update** worked on an iPhone with SideInstaller. It hasn't been tried with SideStore or AltStore.
- Downloading, installing and removing add-ons was tested on a Mac. No add-on has been tried in the game on an iPhone.
- Long sessions, multiplayer, the Nether and iPad are untested.
- The graphics benchmark in the video settings doesn't work: iOS doesn't let an app start a second process.
- The narrator doesn't work on iOS.

## Get it without building

**You need SideInstaller or SideStore, both to install Sunup and to update it.** Sunup isn't on the App Store, and
iOS won't open an IPA by itself. One of these free apps has to sign it with your Apple account and install it:

| App | Good to know |
|---|---|
| [SideInstaller](https://github.com/FrizzleM/SideInstaller) | On iOS 27 it can be set up without a computer |
| [SideStore](https://sidestore.io) | Needs a computer the first time |

You only need one. [AltStore](https://altstore.io) should work too. Get them only from these links, because a fake
copy could steal your Apple account.

### Install Sunup

1. Set up SideInstaller or SideStore with the guide on its page.
2. Download the newest `.ipa` from the [releases](https://github.com/VladutzzTech/sunup-ios/releases) on your iPhone.
3. Open the `.ipa` in SideInstaller or SideStore and install it.
4. Add the game files. The IPA has no Minecraft files and can't install them, so make them on a computer from your own
   copy ([step 3](#3-prepare-the-game-files) below). Then put the `resources` folder in
   **Files > On My iPhone > Sunup**.
5. Open Sunup and tap **Sign in and play**. The Microsoft account has to own Java Edition.

With a free Apple account, the app stops opening after 7 days unless SideInstaller or SideStore refreshes it.

### Update Sunup

**Keep SideInstaller or SideStore on your iPhone.** Sunup can't install an update without one of them.

1. Open Sunup. If there is a newer version, it shows **Update**.
2. Tap it, and pick the app you installed Sunup with if it asks.
3. Confirm in that app. Your worlds and game files stay.

- Use the same app and the same Apple account as the first time. Otherwise the update may arrive as a second Sunup,
  without your worlds.
- Don't delete Sunup to update it. That deletes your worlds.
- Beta 2 and older don't know SideInstaller. Open the new `.ipa` in SideInstaller yourself this once.

SideStore and AltStore can also follow this source for updates:

```text
https://raw.githubusercontent.com/VladutzzTech/sunup-ios/sunup/ios/sunup/source.json
```

## Build it

You need:

- a Mac with Xcode, [rustup](https://rustup.rs) and Java 25 or newer
- several GB of free disk space
- an Apple signing identity, and a provisioning profile that covers your device and bundle ID
- your own Minecraft: Java Edition, with 26.4.1 installed and run once from the official launcher
- a client ID for the sign-in (see below)

### 1. Get a client ID

Sign-in needs an app registration of your own. Don't use the official launcher's ID, Horizon's or anyone else's.

1. In the [Azure portal](https://portal.azure.com), register an app for **personal Microsoft accounts only**. If it
   says you need a directory, a free Azure account comes with one. You don't need a client secret.
2. Under **Authentication**, turn on **Allow public client flows**.
3. Also under **Authentication**, add the **Mobile and desktop applications** platform with the redirect URI
   `https://login.microsoftonline.com/common/oauth2/nativeclient`. If Microsoft still says the app "must be marked as
   'mobile'", check steps 2 and 3, then wait a few minutes.
4. Ask Mojang to approve it at <https://aka.ms/mce-reviewappid>. Until then, sign-in fails at the last step.

Horizon's [notes on sign-in](../docs/microsoft-account.md) cover
this in more detail.

### 2. Build the app

`build.sh` builds the engine, then builds and signs the app. The first build takes a while. Run everything from the top
folder of the repo.

```sh
rustup toolchain install 1.99.1 --profile minimal --target aarch64-apple-ios

IDENTITY="<signing identity>" \
PROFILE="<path to your .mobileprovision>" \
BUNDLE_ID="<your bundle ID>" \
CLIENT_ID="<your client ID>" \
ios/sunup/build.sh
```

`security find-identity -v -p codesigning` lists your identities. After changing only the Swift files, add
`SKIP_ENGINE=1` to reuse the engine.

### 3. Prepare the game files

This turns your own copy of Minecraft into the files the engine reads. It needs the 26.4.1 **server** jar too, from
[minecraft.net](https://www.minecraft.net/download/server).

```sh
cargo +1.99.1 run --locked --profile fast -p horizon-prepare -- \
    --prepare --complete --server-jar <path to server.jar> --output ios/sunup/resources
```

**Or let the app do it.** With the computed tables in the build, Sunup shows an **Install game** button: after a
sign-in with an account that owns Java Edition, it downloads the game from Mojang's servers (about 530 MB) and builds
these files on the device, without a computer or Java. Pack the tables from the folder you just prepared, and `build.sh`
adds them:

```sh
cargo +1.99.1 run --locked --profile fast -p horizon-prepare -- \
    pack-facts --resources ios/sunup/resources --out target/sunup-facts.zip
```

The tables are computed from Minecraft, so they are not in this repository
([why](../docs/prepare-without-java.md#what-it-means-legally)).

### 4. Put it on the phone

`xcrun devicectl list devices` shows your device's ID.

```sh
xcrun devicectl device install app --device <device> ~/Library/Caches/Sunup/Sunup.app

xcrun devicectl device copy to --device <device> \
    --domain-type appDataContainer --domain-identifier <your bundle ID> \
    --source ios/sunup/resources --destination Documents/resources
```

Open Sunup, tap **Sign in and play**, and enter the code on Microsoft's page.

### Updates without another app

iOS can install an update itself if your profile covers the device. Build with
`UPDATE_FEED=<https address of a folder>/source.json`, run
`ios/sunup/package-update.sh <Sunup.app> <https address of the folder> <output folder>`, and upload what it writes to
that folder. The IPA names you and your devices, so keep the address private.

## Good to know

- Deleting the app deletes its worlds. They are in **Files > On My iPhone > Sunup > saves**, so copy them out first.
- Each version of Sunup plays one version of Minecraft, the one its copy of Horizon supports.
- If the game doesn't start, look at `stderr.log` and `logs/latest.log` in the same folder. Check a log for private
  details before you share it.

## What's in `ios/sunup`

| File | What it does |
|---|---|
| `app/App.swift` | Opens the start screen and hands over to the game |
| `app/Start.swift` | The start screen and its steps |
| `app/Dawn.swift` | Draws the landscape |
| `app/Account.swift` | Microsoft, Xbox Live and Minecraft sign-in; the token stays in the Keychain |
| `app/AddOns.swift`, `app/AddOnsView.swift` | Finds, installs, switches and removes add-ons |
| `app/Convert.swift` | Calls the mod converter in [`ios/rust/sunup-tools`](../ios/rust/sunup-tools) |
| `app/Settings.swift` | The settings, storage, logs and links |
| `app/GameFiles.swift` | Reads and writes the game's own settings files |
| `app/Install.swift` | Downloads Minecraft from Mojang and builds the game files, in builds that have the tables |
| `app/Update.swift` | Looks for a newer build and hands it to the app that can install it |
| `app/icon/draw.swift` | Draws the icon |
| `app/fonts` | Jersey 10, the font of the Sunup logo, and its licence |
| `build.sh` | Builds the engine and the app, and signs it |
| `package-update.sh` | Packs a build signed for your devices as an update iOS can install |
| `source.json` | The newest release, for the Update button, SideStore and AltStore |

## Licence

Sunup is under the [GNU LGPL 3.0 or later](../LICENSE), like Horizon. If you share a built app, Horizon's
[third-party notices](../THIRD_PARTY_NOTICES.md) apply to it too. The logo's font, Jersey 10, is under the
[SIL Open Font License](../ios/sunup/app/fonts/Jersey10-OFL.txt).

Sunup is not part of the Horizon project.

NOT AN OFFICIAL MINECRAFT PRODUCT. NOT APPROVED BY OR ASSOCIATED WITH MOJANG OR MICROSOFT.
