# T3 notifications on the Air, mini and iPhone

When you use any app on the MacBook Air, agents running on either the Air or the headless mini stay quiet on the iPhone. When you lock the Air or step away for two minutes, both environments can send new alerts to the phone. The Air can still show desktop banners while you work.

| Air state | Air-hosted agents | Mini-hosted agents |
| --- | --- | --- |
| Unlocked, display awake, keyboard or pointer activity within 120 seconds | Mobile publishing off | Mobile publishing off while the Air's signal is fresh |
| Locked, display asleep or idle for 120 seconds | Mobile publishing on when the helper processes the change | Mobile publishing on after the Air clears its signal |
| Air loses its connection to the mini | Follows local activity | Mobile publishing resumes when the last signal reaches 35 seconds and the mini next checks |

The switch is `t3 connect publish` or `t3 connect publish --disable` for each environment. It covers completions, approvals, questions and Live Activity updates together. Suppressed alerts are not queued by the helpers. A sleeping Air may be unable to finish its own turns until it wakes. The mini continues to run independently.

## Installation

Run these steps from the MacBook Air's fleet checkout. Both T3 environments must already be linked to the same T3 Connect account as the iPhone. Enable agent notifications in the iPhone app and allow T3 notifications in iOS Settings. The mini needs the Xcode Command Line Tools for the build. The Air needs non-interactive SSH access to the mini using the fleet alias with its trusted host key.

```sh
ssh -o BatchMode=yes -o StrictHostKeyChecking=yes macmini true
bin/fleet apply mini t3-alerts
bin/fleet status
```

Push the fleet revision to `origin/main` before applying. The command syncs the mini, builds and signs a universal Mac executable there, installs the mini receiver, then installs the executable and login agent on the Air. Rerun the same command to upgrade. On the mini the receiver uses `~/.local/bin/t3`; on the Air the installer uses `~/.t3/bin/t3`. Both use `~/.t3` by default. For a different Air CLI or data directory, the desk installer takes them as its second and third arguments after the SSH destination.

Configure both preferences on the Air:

1. In **System Settings → Notifications → T3 Code (Nightly)**, disable **Lock Screen** and leave **Allow notifications** and **Desktop** enabled. macOS can still show banners while you work.
2. In **T3 Code (Nightly) → Settings (⌘,) → General → Notifications → Thread notifications**, choose **Notifications only**. T3 plays its own chime independently of the macOS lock-screen banner. This setting silences the chime while locked and unlocked for threads from both environments in the Air's app. The launch agents continue to control iPhone alerts.

## How the signal travels

1. The Air's `local.t3-desk-presence` LaunchAgent checks the console session, lock state, display and system-wide idle time every two seconds. It also listens for sleep and wake events. It reads elapsed idle time without recording keystrokes.
2. On a state change, it sets publishing for the **Air's** local T3 environment. While active it also refreshes `~/.local/share/t3-desk-alerts/active` **on the mini** over SSH about every ten seconds. It removes the marker when away.
3. The mini's `local.t3-mobile-publishing` LaunchAgent checks the marker every two seconds and changes the **mini's** T3 setting on transitions. Missing or expired markers allow publishing.

The installers generate the per-user plists under `~/Library/LaunchAgents`. Installed helpers and the temporary presence marker live under `~/.local/share/t3-desk-alerts`. T3 Connect credentials, its local data, the marker and the generated binary stay on the machines.

## Verify the settings

Run these on the Air. The first command reports desired state. The last two read what T3 actually applied; each prints a single boolean.

```sh
~/.local/share/t3-desk-alerts/desk-presence --status
launchctl print "gui/$(id -u)/local.t3-desk-presence"
ssh macmini 'launchctl print "gui/$(id -u)/local.t3-mobile-publishing"'
~/.t3/bin/t3 connect status --json | python3 -c 'import json,sys; print(json.load(sys.stdin)["publishAgentActivity"])'
ssh macmini '~/.local/bin/t3 connect status --json' | python3 -c 'import json,sys; print(json.load(sys.stdin)["publishAgentActivity"])'
```

Expect `false` on both while working. To observe `true` while locked, schedule the checks before locking or read them from another device. Unlocking and typing on the Air changes the condition being tested. If the two values disagree, check the mini receiver log at `~/Library/Logs/t3-mobile-publishing.log` and whether the SSH alias still works without prompting.

## Test actual delivery

Use two unmuted threads with distinguishable titles, one hosted on each Mac. Keep T3 in the background on the iPhone and check its Notification Center.

1. **Locked Air.** Arrange for the mini turn to finish first, then the Air turn at least 90 seconds later. Lock the Air and leave the lid open. Keep the Air awake at the lock screen through its turn. Expect an iPhone alert for each thread. The locked Air should stay silent and show no T3 banner.
2. **Active Air.** Repeat while using Finder or another app on the Air. Both publishing flags should read `false`. Check for zero new alerts for those two turns on the iPhone.

In the December 10, 2026 lock test, the iPhone received both alerts. After disabling the Air's native T3 lock-screen banner, the lock-screen retest passed. In the staggered run the mini finished at 14:00:25 IST and the Air at 14:04:01 IST; the second phone alert was confirmed separately. The Air had gone offline between turns and needed to be woken at the lock screen. Both publishing flags were also verified off while the Air was active. The two-completion active test above checks suppression on the physical phone.

In the sound retest that day, mobile publishing was on when the mini finished at 14:19:22 IST and when the Air finished at 14:21:36 IST. The Air was confirmed locked for the second completion. With **Notifications only** selected, the iPhone alerted and the Air stayed silent for that completion.

## Remove the helpers

Run on the Air. This unloads the two agents, removes their login plists and explicitly restores normal T3 publishing for both environments.

```sh
launchctl bootout "gui/$(id -u)/local.t3-desk-presence"
rm -f ~/Library/LaunchAgents/local.t3-desk-presence.plist
~/.t3/bin/t3 connect publish
ssh macmini 'launchctl bootout "gui/$(id -u)/local.t3-mobile-publishing"'
ssh macmini 'rm -f ~/Library/LaunchAgents/local.t3-mobile-publishing.plist ~/.local/share/t3-desk-alerts/active && ~/.local/bin/t3 connect publish'
```

To restore T3 banners on the Air's lock screen, re-enable **Lock Screen** in its per-app notification settings. To restore the desktop chime, choose **Notifications with sound** in T3’s **Thread notifications** setting.
