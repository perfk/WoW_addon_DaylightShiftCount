# Daylight Shift Count (DaylightUI Plugin)

A plugin for [DaylightUI](https://daylightui.com) on WoW: Forever. It puts a number on each druid form's button on DaylightUI's stance bar: how many times your current mana lets you shift into that form.

The number is your mana divided by the form's mana cost, rounded down. It keeps counting in combat, where the game hides your mana from addons.

## Features

- A count on each form's stance button, in your class color.
- Red at 0 shifts left, yellow at 1 (colors can be changed).
- 10 or more shifts shows as 9 with a small raised +, or as 9+, hidden, or the full number.
- Dims the number on forms you can't use right now, like Aquatic Form on land.
- Only show when low: hide a form's number until your mana covers only a few more shifts.
- Turn each form's number on or off.
- Font, size, outline, shadow, position and color.

Settings: `/dui`, then Plugins > Shifts.

## Requirements

- WoW: Forever
- DaylightUI with its Action Bars module turned on

## Bug reports

Run `/shiftcount` in game and include its output, plus any error from [BugSack](https://www.curseforge.com/wow/addons/bugsack), in your issue.

## How it works

Out of combat the count is plain maths. In combat your mana is a secret value that addons can't divide, so the addon builds a stepped curve per form, with a step at each multiple of its cost, and lets the game run your mana through it with `UnitPowerPercent`. The result goes straight to the text, which accepts secret values.

The numbers are drawn on DaylightUI's `API.Attach` layer over its stance bar, through DaylightUI's public plugin API (`DaylightUI/API.md`). The addon never touches the game's protected stance buttons.

## Releasing

Releases are built and uploaded by the [BigWigs Packager](https://github.com/BigWigsMods/packager) GitHub Action:

1. Add the change to `CHANGELOG.md` under a new version heading.
2. Commit, then tag and push: `git tag v1.1.0` and `git push --tags`.
3. The action zips the addon, puts the tag into the `.toc` version and uploads it to CurseForge and to a GitHub release.

The repo needs a `CF_API_KEY` secret (a CurseForge API token) for the CurseForge upload.

## Contributing and maintainers

Pull requests are welcome. If the maintainer has gone quiet, open an issue asking to take over. The MIT license also lets anyone fork it and keep it going.

## License

MIT, see `LICENSE`.
