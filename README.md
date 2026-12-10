# Total Eclipse

`/eclipse history` shows recent observed proc and meter history. Unavailable readings remain unknown.

[![MasterRed](https://img.shields.io/badge/MasterRed-Play%20smarter%20%7C%20Know%20more-DB353A?labelColor=141416)](https://github.com/masterred92) ![WoW: Forever](https://img.shields.io/badge/WoW%3A%20Forever-Interface%2016001-C8A165?labelColor=141416) ![Independent developer](https://img.shields.io/badge/Independent-Developer-E7E7EA?labelColor=141416)

**Track Eclipse charges and fast Starfires.**

[Download on CurseForge](https://www.curseforge.com/wow/addons/total-eclipse) · [Explore MasterRed addons](https://github.com/masterred92)

## Quick start

1. Install the WoW: Forever version from CurseForge.
2. Enable the addon at character selection and enter the game on the appropriate class.
3. Type `/eclipse test` to preview the alert; see the slash commands below for configuration.

## Overview

Eclipse counter for Balance Druids: flashes ECLIPSE! with your charges, counts fast Starfires, charges lost to the cap or the clock, then Starfire's share and average from the game's own damage meter.

Made for **WoW: Forever** (client 1.60.1, Interface 16001). It only shows for a Druid; the colours and alert sound follow the talent tree you have the most points in.

## How the numbers work
- Every Wrath gives Eclipse charges that cut your next Starfires' cast time, up to 4 charges, for 15 seconds.
- Every Starfire is sorted **fast** (cast on a charge, one charge used) or **slow** (no charge).
- **Wasted** charges: Wraths cast while you already hold 4 (capped), and charges still left when Eclipse runs out.
- After combat: Starfire's share of your damage and its average hit, with Wrath and Moonfire, from Blizzard's own damage meter.
- When the client hides the buff in combat, Total Eclipse tells a fast Starfire by its cast time (shorter than the normal one it learns from your own casts). Gains and wasted charges are only counted when the buff can be seen. When the buff is hidden, the learned normal cast time is scaled by UnitSpellHaste when that stat can be read. In combat the game may hide it, so a haste change mid-fight can be misread until it can be read again. A fast Starfire is at least 150 ms shorter than the (scaled) normal time.

Damage and healing numbers are never guessed: in combat the game keeps them secret from addons, so they are read from Blizzard's own meter once the fight ends. If a number can't be read, the box says so.

## Features
- ECLIPSE! flash with your charges and the seconds left
- Fast and slow Starfire tally, and Wraths cast
- Capped and expired charges counted as wasted
- Starfire, Wrath and Moonfire share and Starfire average after every fight
- Best Starfire average of the session, with its own sound
- Fight and session counts, saved between sessions (`KennyTotalEclipseDB`)
- Finds its own spell IDs: on the first proc it matches the real buff or cast by name and behaviour and saves it, so nothing needs setting up
- Idle fade, compact strip, click-through when locked, right-click quick menu
- The box icon is original art made for this addon by Kenny's team. Sounds and the in-game frame textures are Blizzard's.

## Slash commands
- `/eclipse` (or `/totaleclipse`): help
- `/eclipse test`: 10-second preview of the proc look
- `/eclipse lock` / `unlock`, `resetpos`, `scale 0.5-2`, `size [w] [h]`, `show` / `hide`
- `/eclipse sound every|spend|record|off`, `/eclipse soundfile theme|<name>`
- `/eclipse fade`, `compact`, `clickthrough`, `menu` (right-click the box for the same menu)
- `/eclipse meter`: what the damage meter shows for your last fight
- `/eclipse relearn`: forget the spell IDs the addon learned by itself (it finds them again on the next proc)
- `/eclipse learn`, `learn show`, `learn clear`: learn mode, records spell IDs, buffs and meter lines
- `/eclipse theme`, `debug`, `report`, `reset` (clears the session)

## Development
`tests/run.sh <path to wow-ui-source, forever branch>` runs `luac -p`, luacheck, the locale check, the mock-client tests and the checks against Blizzard's Forever API docs.

## License
MIT, see [LICENSE](LICENSE).

## More from MasterRed

- [Heat Check](https://github.com/masterred92/HeatCheck)
- [Overload Bearing](https://github.com/masterred92/OverloadBearing)
- [Complete addon collection](https://github.com/masterred92)

Independent project; not affiliated with Blizzard Entertainment.
