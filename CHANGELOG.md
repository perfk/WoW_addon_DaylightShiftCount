# Changelog

## v1.0.0

First release.

- A number on each druid form's button on DaylightUI's stance bar: how many times your current mana lets you shift into that form.
- Works in combat, where the game hides your mana from addons.
- Red at 0 shifts left and yellow at 1, with your own colors.
- Ten or more shifts reads 9 with a small raised +; can also be 9+, hidden, or the full number.
- Dims the number on forms you can't use right now, like Aquatic Form on land.
- "Only show when low": hide a form's number until your mana covers only a few more shifts.
- Turn each form's number on or off.
- Font, size, outline, shadow, position, nudge and color (class color by default) in `/dui` under Plugins > Shifts.
- `/shiftcount` prints what the addon sees, for bug reports.
