# Mac regression check for Recently Watched

Use a test profile with three recent titles, including an episode and a movie. Use a private test provider and clip. Include a history entry with a position but no source, then one with a matching source.

1. Open Discover at 1,320 points wide or wider. Wait for a 16:9 Spotlight backdrop and the card posters to load. A blank backdrop or a narrow window can hide this bug.
2. Click the visible dots on each card with the pointer. Verify the menu belongs to that card and includes Choose source, Start over and Remove for unfinished titles. Press Escape to dismiss it. Keyboard and accessibility actions alone can bypass the overlapping image.
3. Click Resume on the entry with no source. Verify a source suggestion shows the saved time. Cancel and check that playback never started.
4. Confirm the suggestion, play the private clip, then go back. Click Resume again. Expect the same file at the saved time with no source picker.
5. Resize to a narrow window, scroll the row horizontally and repeat on the last card. Verify the poster still opens details and the Spotlight buttons still work.
