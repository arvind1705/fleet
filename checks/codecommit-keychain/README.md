# CodeCommit keychain check

Sends a phone alert (ntfy topic `fleet`) when Git starts saving CodeCommit passwords in a Mac's login keychain again.

## Why

Homebrew and Apple Git enable the `osxkeychain` credential helper machine-wide. CodeCommit HTTPS logins are temporary: the username is a temporary AWS key plus session token, and the password expires in 15 minutes. The keychain treats every new username as a new entry, so each fetch or push added one that never expired. Between July and November 2026 the Air collected 28,792 of them (up to 252 an hour), which grew the login keychain to about 150 MB. The mini had about 4,500.

The fix is the blank `helper =` line in each Mac's CodeCommit credential block ([Air](../../hosts/air/README.md#codecommit-work-repos), [mini](../../hosts/mini/README.md#codecommit-work-repos)). This check notices if that fix is lost, a Git app saves passwords its own way, or another CodeCommit region is used.

## How it works

- `check.sh` runs hourly and at login from the user LaunchAgent `local.codecommit-keychain-check`. It lists keychain entry attributes with `security dump-keychain` (no passwords, no prompts) and counts servers named `git-codecommit.*`.
- It alerts when the count is higher than at the previous run, and once more when it drops to zero. A shrinking count stays quiet.
- State: `~/.local/share/codecommit-keychain-check/last-count`. Log: `~/Library/Logs/codecommit-keychain-check.log`.
- Needs Tailscale for ntfy. A failed send leaves the count unsaved, so the next run tries again.

## Install

From the Air, after pushing to `origin/main`:

```sh
bin/fleet apply mini keychain-check
```

It installs on the mini and on the Air. Installing starts from the current count, so existing entries don't alert.

## Check

```sh
tail -3 ~/Library/Logs/codecommit-keychain-check.log
launchctl print "gui/$(id -u)/local.codecommit-keychain-check" | grep -E 'state|last exit'
```
