# Boards, second version

Agreed and built December 31, 2026. Screens: `docs/boards-mockup.png`, kept out of git because it shows real faces. It replaces the first version (`54e2be2`).

## The idea

A board is the list of photos you want from a trip, not a folder. You fill it before you leave, shoot from it when you're there, and it ends up holding your own photos.

What was wrong with the first version: a third row of buttons under Solo / Duo and the places, boards that only show a name, two hidden steps to add a pose, and nothing about them in the camera.

## Flows

1. **Plan:** Saved, New board, name it, pick places if you like, pick poses, Done. A new board is only made on Done, so closing the picker leaves nothing behind.
2. **Save something you see:** bookmark, "Add to board" in the bar that already shows up, pick the board.
3. **Shoot:** open the board, tap a pose. Or tap "Find one that fits here", scan, and the board's poses that fit come first. "Swap pose" shows the board's next pose and opens on the board.
4. **Look back:** a pose you shot shows your best take, with the pose as a small sticker.

## Rules

- Solo and duo poses sit together on a board. The switch only filters the rest of Saved.
- A pose counts as shot when it was shot from the board, so an old take of the same pose doesn't check it off.
- No percentages, reminders or streaks. The count is only words.
- Deleting a board keeps saved poses and shots, and can be undone.

## Built differently from the mockup

- "Swap pose" has two tabs, the board and "More poses". The second is the list from before, with its Solo / Duo switch.
- Scan results stay one row. Poses from the board come first, with the board's name on them.
- Renaming and changing places are one screen, "Edit board".
- Once everything is shot, the button is "Add poses".

## Later

- Sharing a whole board as one picture.

## Motion
- **Picking:** the person flies off their card onto the pile, the plus turns into a tick and the count rolls. Taking one off shrinks it away.
- **Opening a board:** its cards come in one after another.
- **After a shoot:** the board waits until the camera has closed. Then the pose turns into the photo and drops under "Shot" while the others close up.
- **In the camera:** the next pose on the swap button changes with a pop and hops after a take. The line under the tabs slides.
- **Adding:** people pop up on the covers as the sheet opens, and the added one pops up in "Added to".
- **Reduce Motion:** everything above fades in place instead.
