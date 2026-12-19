# QuantumHangar [EOL]

[![Build](https://github.com/SE-Nexus/QuantumHangar/actions/workflows/build.yml/badge.svg?branch=master)](https://github.com/SE-Nexus/QuantumHangar/actions/workflows/build.yml)

Official releases are built and published by [GitHub Actions](.github/workflows/build.yml): the plugin to [torchapi.com](https://torchapi.com) and the HangarMarket mod to the [Steam Workshop](https://steamcommunity.com/sharedfiles/filedetails/?id=2015575529). See [Build and publish](#build-and-publish).

This plugin is now marked as EOL. No planned additional features are planned, but updates can still occur if I feel like it and of course on keen game updates.


**This plugin creates a server-side hangar for your grids. (Grid Garage)**  I recently wanted to create a hangar plugin such that players had the ability to buy and sell player-made ships in a server or cross-server environment. For those wanting similar things, look no further for this was a pain-in-the-ass to make and took way too much of my time. I finally got everything working and looking halfway decent. And I'm not even freaking finished. That's right. There is probably more to come... more... **FEATURES**. The cursed word of doom for my time and patience.

For those looking for a detailed walkthrough and an example watch this epic video made by ME:
[Feature Video](https://www.youtube.com/watch?v=Ck0DMqywC-w&feature=youtu.be) As always, dont hit that subscribe button. Because I could care less.

If you would like to donate through with PayPal click [here.]([https://paypal.me/Garrett493?locale.x=en_US](https://paypal.me/Garrett493?locale.x=en_US))

Special thanks to  _LordTylus_  for letting me use his existing code for ray-casting and checking the environment around the player. Made this plugin elegant in its player use.

**Current Features**
-   Hangar Market (Cross-Server)
- - Admin BP screen for Public offers
-   Checks for enemy players in the set distance to prevent players from using hangar as a PVP element
-   Command cooldown timer/config (Transfers with players over linked servers)
-   Setting different hangar limits for Normal and Scripter level players
-   Customizable Directory
-   Easy player commands
-   PCU/Block Limit check on grid paste
-   Finds clear spot for grid on grid load from hangar
-   Auto-Orientation with gravity
- Configs for PCU & BlockCount
- BlockLimiter refrence
- Auto-Hangar & Auto-Sell
- Customizable Pricing for saving, loading, and storing grids
- Subgrid compatible
- Cross-Server ECON

**Planned Future Features**
-   Optimizations & Performance
- Work on the projection in the hangar market block: Autocenter, No transparency, etc
- Move all sell commands to the block itself. (Let players select and sell ship via the block)
- Bids & Offers
- Bug Fixes

**Commands**   _Now with Admin Discord Support! (yeah, yeah I know)_

-   !hangar save (Attempts to save grid you are looking at)
-   !hangar load [Name or ID number] (Attempts to load specified grid)
-   !hangar list (Lists all active ships and their pcu values that are in your hangar)
-  !hangar info [Name or ID number] (Provides info about the grid in your hangar)
- !hangar sell [Name or ID number] [price no commas] [String Description]    
	- -Ex: !hangar sell 4 50000 "This is a good starting ship bla bla bla"
- !hangar removeoffer [Name or ID number] (Removes a ship form the market)
-   !hangarmod save (Saves grid you are looking at to owners hangar. Ignores Checks)
-   !hangarmod save [GridName] (Saves grid you are looking at to owners hangar. Ignores Checks)
-   !hangarmod load [PlayerName] [Grid Name or Number] (Loads grid in from players hangar and ignores limits)
-   !hangarmod list [PlayerName] (Lists grids under specified players' hangar)
-  !hangarmod info [PlayerName] [Grid Name or Number] (Provides info of the grid)

**Tips & Tricks:**  The hangar directory folder can be any folder on the server drive. If you want the plugin to be cross-server you  **_MUST_**  point all the plugins to one folder. For example: "C:\HangarStorage"

Copying hangars is as simple as copying the folders inside the directory. You can look up steamIDS. Different timer settings on different servers do work. For example, on server 1 you can have an hour wait while on server 2 you can have a two-hour wait. (It compares times when you stored the grid)

For the Cross-server market: It currently only works as-is on a Single Dedicated PC/Server. I have written it with netcode in mind so for you crazy people who want to do cross boxes... you can, you just need to PM me so we can discuss. That will require an external application to run on your machine.

Again if you have any questions feel free to pm me or leave issues and requests here

## Build and publish

[.github/workflows/build.yml](.github/workflows/build.yml) runs on the self-hosted Windows runner that also builds NexusGlobal. It builds against that runner's Torch and dedicated server (`C:\ci\torch`, installed by the NexusGlobal workflow).

- **Every push to `master`:** builds `QuantumHangar.sln` in Release like Visual Studio does (plugin zip in `Build`, uploaded as `QuantumHangar_<version>.zip`; mod scripts compiled), then stages the Workshop files (`HangarMarket/Data`, `Models`, `Textures`, `metadata.mod`).
- **To publish:** **Actions → Build → Run workflow** on `master`:
  - **publish_plugin** uploads to torchapi.com. Skipped if the version in `Quantumhangar/manifest.xml` is already there, so bump it first. Tagged `plugin/<version>`.
  - **publish_mod** uploads to [Workshop item 2015575529](https://steamcommunity.com/sharedfiles/filedetails/?id=2015575529) if the mod files changed since the last upload (**force_mod** uploads anyway). Steam ignores uploads with identical files. Tagged `workshop/<date>-<run>`.

Pull requests are not built: a fork's code would run on the self-hosted runner.

### Secrets

| Where | Name | Value |
| --- | --- | --- |
| Environment `release` | `TORCH_API_SECRET` (secret) | torchapi.com upload secret |
| Environment `release` | `TORCH_API_USERNAME` (variable) | torchapi.com author name |
| Environment `workshop` | `STEAM_USERNAME` (secret) | Steam account that owns the Workshop item |
| Repository | `DISCORD_WEBHOOK_URL` (secret) | Optional, posts publishes and failures |

Restrict both environments to `master`. The Steam login is saved in `C:\ci\steamcmd-workshop` on the runner (shared with NexusSyncMod); see the NexusSyncMod README for the one-time login.
