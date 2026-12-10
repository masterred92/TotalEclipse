# Total Eclipse: store text (CurseForge / Wago)

## Summary (under 100 characters)
Eclipse counter for Balance Druids: fast Starfires, wasted charges, Starfire share.

## Description
**Total Eclipse** is a small Eclipse counter for Balance Druids on WoW: Forever.

Eclipse counter for Balance Druids: flashes ECLIPSE! with your charges, counts fast Starfires, charges lost to the cap or the clock, then Starfire's share and average from the game's own damage meter.

### How the numbers work
- Every Wrath gives Eclipse charges that cut your next Starfires' cast time, up to 4 charges, for 15 seconds.
- Every Starfire is sorted **fast** (cast on a charge, one charge used) or **slow** (no charge).
- **Wasted** charges: Wraths cast while you already hold 4 (capped), and charges still left when Eclipse runs out.
- After combat: Starfire's share of your damage and its average hit, with Wrath and Moonfire, from Blizzard's own damage meter.
- When the client hides the buff in combat, Total Eclipse tells a fast Starfire by its cast time (shorter than the normal one it learns from your own casts). Gains and wasted charges are only counted when the buff can be seen. When the buff is hidden, the learned normal cast time is scaled by UnitSpellHaste when that stat can be read. In combat the game may hide it, so a haste change mid-fight can be misread until it can be read again. A fast Starfire is at least 150 ms shorter than the (scaled) normal time.

Nothing is guessed: damage and healing come from Blizzard's own meter after the fight, because the game keeps them secret during it.

### Features
- ECLIPSE! flash with your charges and the seconds left
- Fast and slow Starfire tally, and Wraths cast
- Capped and expired charges counted as wasted
- Starfire, Wrath and Moonfire share and Starfire average after every fight
- Best Starfire average of the session, with its own sound
- Fight and session counts that survive a reload
- Finds its own spell IDs on the first proc (by name and behaviour) and remembers them, nothing to set up
- Idle fade, compact strip, click-through and a right-click quick menu
- The box icon is original art made for this addon by Kenny's team. Sounds and the in-game frame textures are Blizzard's. No libraries to install.

### Slash commands
- `/eclipse` (or `/totaleclipse`): help
- `/eclipse test`: 10-second preview of the proc look
- `/eclipse lock` / `unlock`, `resetpos`, `scale 0.5-2`, `size [w] [h]`, `show` / `hide`
- `/eclipse sound every|spend|record|off`, `/eclipse soundfile theme|<name>`
- `/eclipse fade`, `compact`, `clickthrough`, `menu` (right-click the box for the same menu)
- `/eclipse meter`: what the damage meter shows for your last fight
- `/eclipse relearn`: forget the spell IDs the addon learned by itself (it finds them again on the next proc)
- `/eclipse learn`, `learn show`, `learn clear`: learn mode, records spell IDs, buffs and meter lines
- `/eclipse theme`, `debug`, `report`, `reset` (clears the session)
