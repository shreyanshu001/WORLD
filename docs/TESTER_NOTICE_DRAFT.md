# Pilot tester notice (DRAFT, not approved)

> **For the owner, not for testers.** Drafted by the agent on 2026-11-30 from the code and `docs/DATABASE.md`, `docs/DECISIONS.md` (D-039) and `docs/SECURITY_AND_PRIVACY.md`. It is a proposal. Nothing here is shown in the app, and nobody has been sent it. Before it is used:
> - **Bracketed items** are decisions you have not made yet: who runs the pilot, a contact address, how long data is kept, and the pilot area.
> - **Accepted risks stated plainly:** no backups (D-042) and the soft deletes below. Change the text if you change those decisions.
> - **Accuracy:** each statement matches the build merged in `main` on 2026-11-21. Recheck it if the app changes before the pilot.
> - **Scope:** this is not a legal privacy policy. If testers are outside your own circle, get one written.
> - **Open question, photo location:** whether a photo's embedded GPS location reaches the server is not established. The image plugin copies GPS tags into the resized photo when they are present. Android's documentation does not say whether its photo picker removes them first. Check on a phone with a geotagged photo before the pilot (see `docs/PROGRESS.md`). Until then the notice tells testers to assume the location goes with the photo.

---

## Testing WORLDS: what you should know

Thank you for trying WORLDS. This is an early test with a small group. Here is what the app does with your information while you test it.

**Who runs this test:** [owner's name or team], contact [email address]. Ask us anything, or ask us to delete your account.

### Your account
- You sign up with an email address and a password, and choose a username.
- Anyone using the app can see your username and the Worlds you publish, even without signing in. Nobody sees your email address.

### Your location
- WORLDS asks for your location only when you tap one of three buttons:
  - "Find Worlds near me" on the map;
  - "Check my location" on a World;
  - "Use my location" while placing a World you are making.

  It never tracks you in the background.
- **Finding Worlds:** your phone's position is used to search for Worlds near you and is not saved.
- **Unlocking a World:** your position is sent once to check that you are close enough, and is not saved. What is saved is that your account unlocked that World, when, and how many times. Because the World's place is known, **that record shows that you were at that place at that time.** Only you can see it in the app; the people running the test can see it in the database.
- **Publishing a World:** the place you choose is saved with it, and anyone using the app can see it on the map. Choose a public place that is safe to reach, not your home.
- **Photos:** a photo can hold the place where it was taken. Assume that location is uploaded with the photo. If you don't want that, turn off location tagging in your camera before taking it, or use a photo without it.

### What you make and do
These are saved with your account:
- Worlds you create, including drafts and images you add.
- Your progress through each World you play.
- Worlds you save.
- Reports you send. The creator of a World you report is never told who reported it.

### Usage counts
To learn whether the app works, it counts four steps: opening Explore, tapping a World on the map, opening a World's details, and trying to unlock one (and whether that worked). Each count carries a random number that changes every time the app starts. It does not carry your account, the World or your position. We read these counts as daily totals.

In a group this small, we could sometimes work out which account an unlock count came from, because the unlock is also saved with your account at the same moment. We do not set out to do this.

No advertising or analytics companies receive anything, and the app reads no device or advertising id.

### Where it is stored
- Data is kept in a Supabase database [region to confirm].
- The map comes from OpenFreeMap, which receives your phone's ordinary web requests for the map area you are looking at. This happens for any online map.

### Things to know before you start
- **This is a test.** There are no backups. Data could be lost, and the service may pause if nobody uses it for a week.
- **Deleting a World hides it, but does not erase it.** It disappears from the app for everyone, including you, but its contents stay in the database. Ask us if you want something erased.
- **Crashes are not reported to us automatically.** Please tell us when something goes wrong.
- **Keep your eyes up.** Do not use the app while walking into traffic, and stay off private or unsafe property.

### How long we keep it
[To decide. For example: accounts and Worlds until the end of the pilot plus a set period, then deleted. Usage counts older than 90 days are cleared, but only when someone next opens the app; if nobody does, they stay until we delete them.]

By continuing you agree to take part on these terms. You can stop and ask us to delete your account at any time.
