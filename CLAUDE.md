# Read README.md first

It has what this app is, how it's built and shipped without a Mac, where everything is, what's
known about the phone, and what's still open. Keep it true: when you change something it
describes, change it there in the same commit.

The rules that matter most:

- **No Mac here.** The app only compiles on GitHub's Macs. Check what you can on Linux first
  (`tools/check/all.sh`, `tools/check/hubkit_linux.sh`), then one compile check, then the release.
- **Don't run Mac tests or app screenshots.** The owner asked for that: they take too long.
- **Every commit message ends its title with `[skip ci]`**, or a push starts half a dozen Mac jobs.
- **This repository and its logs are public.** Never put in, or print, a key, an e-mail, a device
  id, the team id or anything about the owner. Secrets live in GitHub Actions secrets only.
- **Say what costs money before it does.** So far nothing does.
- **Looks:** a visible design change is shown as a sketch and approved before it's coded. Fixes and
  features that hardly change the look are just built. No explaining texts in the app, no purple.
- **The app never makes sexual or suggestive pictures**, and nothing explicit goes to a cloud
  model. Keep the checks that see to it (README, "Rules the app keeps").
- Say plainly what was and wasn't tested. Nobody but the owner can try things on the phone.
