# Changelog

All notable changes to MacPocket are documented in this file. Each release lists only the
sections that apply, in this order: Features, Improved, Changed, Fixed, Removed, Security.

## Unreleased

## 1.6.4 — December 29, 2026

### Features
- Developer › Ghostty creates and edits the Ghostty terminal’s config visually: themes, fonts, window, behavior and shortcuts with a preview.
- It checks your Ghostty config for settings that do not do what they seem to and fixes them in one click.
- Ghostty checks every change before it is saved, the old file is backed up, and a running Ghostty 1.4 or later reloads at once.
- Disk Cleaner lists a Rust project’s target folder by part, so its incremental cache can go while compiled dependencies stay.

### Improved
- Disk Cleaner leaves Rust target folders alone while cargo or the Rust compiler is running.

## 1.6.3 — December 24, 2026

### Improved
- Open MacPocket pages stop their readings while the displays sleep, which saves power.
- MacPocket uses less processor time while other apps open menus, tooltips and small windows.

### Changed
- Saving in the screenshot editor keeps the original and writes an edited copy next to it; saving again updates that copy.

### Fixed
- Task Manager and the menu bar’s CPU list name what really uses the CPU, short-lived programs included, and add up to the total.
- The CPU alert and the health text name the programs that keep the processor busy, even with no list open.
- A settings file with a wrong number of days to keep no longer clears the clipboard history.
- When shrinking a file with several hard links stops halfway, Disk Cleaner puts every name back, or names those it could not.
- Fans return to automatic when MacPocket stops responding, also after the clock of the Mac is changed.
- Cleaning old coding records keeps a project folder it cannot read, together with the assistant’s notes in it, and says so.
- Shrinking a folder in Disk Cleaner can be stopped, also while a large file is compared; the file in progress keeps its original.
- A screenshot history that can’t be read is kept, and one that can’t be saved is reported.
- Disk Cleaner no longer archives or shrinks a folder twice after a double click, and starts neither those nor a removal during a scan.
- The energy list includes a program from the moment it starts.
- AI usage finds signed-in accounts right away when tracking was turned off and on again during the search.
- Extracting a multi-part RAR archive says that its parts could not be read when their disk is ejected, not that the archive is damaged.
- Imported Benchmark and stress test choices stay when you change one of them.
- AI usage, Bluetooth, Wi-Fi scanning, the weather and Disk Cleaner’s automatic checks go on after the clock of the Mac is set back.
- Pins imported into the Command Bar stay when you pin something else.
- The largest items Disk Cleaner lists for a folder are up to date after a scan or a shrink.
- A window with a minimum size stays fully on the screen when it is placed from its Dock preview.
- Add AI Account: the provider buttons all have the same height.
- English counts of one read “1 event” and “1 device” instead of “1 events” and “1 devices”.
- Faint notes on the Volume Mixer, Local Network, Toolchain and USB pages are easier to read.
- Local Network: opening a device’s details in a narrow window no longer squeezes the page.
- Local Network: the filters and the search field are no longer cut off in a narrow window.
- Local Network no longer says the router may be asleep when it only ignores pings.
- The menu bar clock turns the minute on time after the Mac wakes or the system time changes.
- The menu bar preview in the Stats Bar settings names the View menu as macOS does.
- Developer pages: the “…” button is as tall as the button beside it.
- Power Schedule in English says Startup and Shutdown instead of Start and Stop.
- Power Schedule: the day buttons no longer run past the edge in a narrow window.
- Power Schedule: VoiceOver reads the day buttons with the full day name.
- The badges of a project stay on one line in a narrow window: they go under its name instead of on top of each other.
- In a narrow window, Projects on the Developer page shows its whole search hint and the summary on one line.
- With Reduce Motion on, the setup window and the Stats Bar list no longer spring and slide.
- Setup’s last page shows permission names in full, and each button says whether it asks or opens System Settings.
- Text Snippets: the card fills the page when there are no snippets yet.
- Window Switcher: the two permission cards line up at the top.
- Internet Control no longer stays busy when you activate the extension while the page is loading.
- Internet Control says so when no more rules can be added, instead of doing nothing.
- The leftovers scan names the folders it couldn’t read or read only in part.
- Link cleaning keeps the chosen Instagram photo and the seller in Trendyol and Hepsiburada links.
- Night mode follows the sun in Samoa, Tonga and Kiribati, where it treated the whole day as night.
- Night mode asks for the location again when the first try fails.
- Shelf uses imported or reset settings right away, without a restart.
- Task Manager says that its memory column shows each process’s footprint, not RSS.
- The daily forecast from WeatherAPI shows the right days in the Americas.
- A city with a doubled name, such as Walla Walla, keeps its full name when you pick it in the weather.
- A partly cloudy night shows a moon instead of a sun in the weather and the menu bar.
- A clear night from Tomorrow.io shows a moon instead of a sun.
- A Wi-Fi channel whose width macOS does not report is no longer shown as 20 MHz.
- Moving a window that cannot be resized no longer reports that the app refused.
- Saving window places while displays change says that nothing was saved, instead of saved 0 windows.

## 1.6.2 — December 23, 2026

### Improved
- Task Manager’s columns and view choices are part of Reset All Settings and of the settings file.

### Changed
- The Turkish texts of the SSH pages address you informally, like the rest of MacPocket.

### Fixed
- A crash or a full disk no longer costs the whole screen recording when the microphone is silent or unplugged.
- Shrinking a file over 128 MB in Disk Cleaner now compares the whole copy with the original before replacing it.
- Resetting or importing settings also deletes the API keys of the AI Usage accounts it removes.
- Disk Cleaner no longer lists or cleans a row you hid while a scan was running.
- An SSH backup is no longer deleted at once when older backups carry a later date.
- Saving SSH files works again when an old backup is locked and cannot be deleted.
- Extracting a RAR archive no longer fails now and then while another copy of MacPocket extracts one too.
- Undo in the screenshot editor still works after saving, so a wrong mark can be taken back.
- Sound stays in sync in long screen recordings, also when the microphone skips now and then or its clock is slightly off.
- Brightness and volume reach a monitor that is still waking, and night mode no longer takes its old brightness for the day level.
- Homebrew’s automatic update skips an app you open, or a package you switch off, while it is running.
- Warnings, errors, metric values and Task Manager growth are easy to read in light mode.
- Every time of day is written on the 24-hour clock, such as 17:05, also on a Mac set to 12-hour time.
- When something other than a RAR archive goes wrong, MacPocket says what it was instead of calling the archive damaged.
- AI Usage writes percentages the way your region does, like the rest of the app.
- The Command Bar names the keys that work on the selected row, such as plain text paste and Show in Finder.
- Corrected English labels: Shut Down for simulators and scheduled power events, Not connected for sound devices.
- A monitor that is slow to answer after wake is no longer dimmed a second time in software.
- A monitor’s brightness is no longer left dimmed when MacPocket quits right after changing it.
- Labels and controls line up across the cards of the Mouse page.
- The badges of a project stay readable in a narrow window on the Developer page.
- The pause and stop buttons of a screen recording are easier to read and to click.
- A screen recording whose file could not be closed in time is no longer deleted afterwards.
- With Reduce Motion on, detail panels and screenshot previews appear without sliding.
- Unplugging headphones no longer turns up speakers that are already quieter than the chosen level.
- The Task Manager summary shows every value in full in a narrow window.
- The Type column of Task Manager shows “Background” in full.
- The Turkish texts call the Trash by one name, the one Finder uses.
- With VoiceOver, copy, pin and delete work on every row of the clipboard page.
- VoiceOver reads the row you reach with the arrow keys in the clipboard panel and the Command Bar.
- The weather keeps updating by itself after its API key could not be read once from a locked keychain.
- The Mac Status widget no longer goes on showing MacPocket as running when it quits during an update.
- A GIF of a recording that stays still for more than eleven minutes keeps its full length.
- Internet Control says when the filter still uses the earlier rules after a settings reset or import.
- Resetting or importing settings reaches the LAN Scanner at once, including its new-device watch.
- Live tool output no longer shows broken characters in very long lines with Turkish letters.
- Maintenance keeps an imported task selection when you change it afterwards.
- Resetting settings turns off the option that stops Music from opening, without a relaunch.
- Projects no longer calls a repository clean when its detached HEAD has commits that are on no branch.
- Images pasted on the Shelf are no longer lost when the Library folder is a link to another disk.
- Shrinking a folder no longer splits a file with several hard links when one of them is in a read-only folder.
- Shrinking a folder keeps the original file when the compressed copy cannot be read back completely to compare it.
- Simulator links and push payloads, which can hold tokens, are no longer written to the settings file.
- Backing up SSH names the files that could not be copied into the backup.
- SSH backups that cannot be read show the reason instead of a comparison with everything removed.
- Plugging a display back in right after unplugging it puts the windows back and no longer loses their saved places.
- Window Layout moves a window that cannot shrink to a smaller display instead of leaving it on the edge of its old one.
- Restoring a window’s previous position keeps it in view when the display it was on is no longer connected.

## 1.6.1 — December 23, 2026

### Features
- A new Mac Status widget in three sizes shows the readings you choose, as rings, bars, trends or numbers.
- Screenshots and recordings can be shared from the editor, the history and the last recording.
- Clipboard History opens a copied link in the browser and copies the text in a copied image, from the item’s context menu; ⌘O opens the link in the panel.
- The Command Bar starts, stops, pauses and resumes a screen recording and stops Keep Awake.
- Save your last screen recording as a GIF from the Screen Recording page; the video stays where it is.
- Volume Mixer’s Reset All clears every app you changed, including the ones not using sound now.

### Improved
- The message after a screen recording or GIF has a Show in Finder button, and the page opens the recording folder.

### Fixed
- Deleting a project archive in Disk Cleaner now asks first and says when the archive is gone.
- A clipboard history search or type with no match no longer says the history is empty, and Clear Search shows every item again.
- The clipboard history calls a copied web address Link instead of Connection in English.
- In the clipboard history panel, deleting or pinning an item no longer jumps to the first row, so a quick second ⌘⌫ deletes the next item, not another one.
- The Command Bar sets the brightness when the percent sign comes before the number too, as in “brightness %50”.
- Restoring the previous hosts file now asks first when you have unsaved changes.
- Local Network stops pinging the selected device while its window is minimized or covered.
- A monitor’s brightness, contrast and volume now change while you drag the slider, not only after you pause.
- Dragging the volume of a muted monitor turns its sound back on.
- A recording that can’t start, or ends with a problem, says why over the app you are in, also when started with the shortcut.
- Quitting during a recording tells you that what you recorded so far is saved.
- If the recording folder is gone when a GIF recording ends, its video is kept in Movies and MacPocket says where.
- When a GIF can’t be made, the message says the reason in words instead of an error code.
- A screen recording cut short by a full disk or a crash still opens, usually missing only its last seconds.
- VoiceOver names the screenshot editor’s colors, widths and selected tool and reaches every preview action; the picture size is readable.
- Closing the screenshot editor or quitting MacPocket with unsaved edits asks first instead of losing them.
- A screenshot that can’t be taken or saved shows a notice on screen, and Grant Access opens System Settings.
- A screenshot is kept when sleep or a display change interrupts saving, and Edit no longer closes its preview during another capture.
- Resetting all settings now names the accounts, rules and saved entries it deletes.
- Importing settings asks before it replaces your current ones.

## 1.6.0 — December 23, 2026

### Features
- Double-click a RAR archive in Finder, or right-click it and choose Extract Archive, and its files appear next to it without opening MacPocket.
- The gesture, scroll mode and other extra buttons of Logitech mice can be given actions, without Logitech's own software.
- Scroll direction, speed, smoothness and the other scroll settings can differ per app, in the same app profiles as the mouse buttons.
- Mouse button profiles list apps with icons, mark the profile in use now, and can be switched off, copied or added from open apps.
- Screen recordings can show a ring where you click, for area, window and full-screen recordings.
- Screen recordings can be paused and resumed from the recording bar or the page; the paused time is left out of the file.
- Screen recordings can be saved as a looping GIF, made after recording at up to 960 pixels wide and 15 frames a second, without sound.
- Screenshots can wait 3, 5 or 10 seconds before capturing, so menus and hover states can be opened first.
- Copy Text on a screenshot’s preview card and in the editor puts the text in the picture on the clipboard.
- Screenshot editor: a rectangle tool outlines an area in the chosen color and thickness.
- Screenshot editor: a crop tool keeps only the area you drag over; undo brings the rest back.
- Screenshot quick copy: each capture goes to the clipboard and shows briefly in the corner instead of the preview card, then closes by itself.
- Screenshots can be saved to the chosen folder, to a place asked for after each capture, or not saved at all.
- Search in Settings finds single settings, on tool pages too, in Turkish or English, opens and marks them; the Command Bar finds them too.
- Shortcut recorders now catch keys other MacPocket tools use, name the tool that has them, and warn when macOS uses them too.
- Screenshot shortcuts can go back to their default keys, and the warning beside a shortcut says whether macOS or a screenshot app has it.

### Fixed
- The Mouse page asks for Bluetooth permission when it finds no mouse, instead of saying none is connected while a Bluetooth mouse is hidden.
- Mouse buttons are left unchanged until you pick an action, and Back and Forward use the app's own command or the mouse's back and forward buttons.
- After a screenshot, focus returns to the app you were using instead of staying on MacPocket.
- Grab from Screen reads small text in large selections, such as a whole 5K screen, instead of missing most of it.
- Keep Awake shows the chosen end time correctly on days when the clocks change.
- The weather panel shows the last update time in 24-hour form.
- The automation time limit menu shows an imported limit instead of staying empty.
- Importing or resetting settings no longer deletes the saved clipboard history when it turns off saving to disk; only switching it off yourself does.
- Fan speeds, display brightness, weather, Internet Control, the LAN scanner and other tools keep imported or reset settings after the next change.
- Desktop Tidy's kept-back files and Night Shift's saved state stay on this Mac: export, import and Reset leave them alone.
- Cancelling a speed test right after starting it now stops it, and saved screenshots are readable like other files.
- Benchmark no longer risks quitting when its core activity view is shown at zero size.
- Tools that read other programs' output no longer show empty or cut-off results when the Mac was very busy or asleep at that moment.

## 1.5.9 — December 22, 2026

### Features
- The Command Bar answers sums, percentages and length, weight, temperature, data size and time conversions in its first row; Return copies the result.
- The Hash tool checks a file: drop it or choose it, see its MD5, SHA-1, SHA-256 and SHA-512, and compare with the checksum a download page publishes.
- Task Manager can keep the Mac awake until a chosen process ends, from its right-click menu; Keep Awake shows which process it waits for.
- Screen Recording records the full screen, an area you drag or a single window, picked the same way as a screenshot; the shortcut uses the last choice.

### Fixed
- Clipboard history no longer replaces a saved history it could not read with new copies, so pinned items are kept until it can be read.
- Clipboard history no longer holds up MacPocket at launch while it reads a large saved history.
- Storage Location now finds the Go module cache when GOPATH was saved with go env -w, instead of showing and moving the default folder.
- The network scan keeps the MAC addresses found in the other ranges when one range fails in the helper, and still shows the error.
- Internet Control lists a connection once even when it is open on two descriptors, and no longer lists closed sockets.
- Projects notice a commit on a branch with a slash in its name, made in another worktree, right away instead of after up to 30 seconds.
- Menu bar readings and resource alerts no longer freeze when a mounted network share stops answering.
- CPU percentages in the process list no longer spike after a quick refresh.
- Close Protection, App Freezer, Screen Recording and Keep Awake rules apply imported or reset settings at once.
- Reset All Settings keeps the Weather menu bar item on, as on a fresh install.
- Forgotten Processes, Clipboard History, Screenshot, the mouse and trackpad tools and others keep imported or reset settings after the next change.
- App Freezer keeps its record of frozen apps on this Mac: Reset no longer clears it while apps are frozen, and export and import leave it out.
- English counts of one now read correctly (1 task selected, 1 open file, 1 item removed).
- The shortcut recorder no longer keeps its modifier warning after a shortcut is saved or recording is cancelled.
- Pasting an image onto a full shelf now says the shelf is full.
- The Keep Awake automation app warning clears once a later pick succeeds.
- Picking the same app twice in Close Protection or App Freezer adds it once, so removing it no longer takes a second row along.
- Returning to a weather source you left mid-load no longer shows an empty panel with Refresh disabled; it loads right away.
- Switching off remembering changes during an automatic System Data scan or clean no longer brings the erased history back; a failed erase is now reported.
- Window shortcuts pressed while an app is not responding no longer replay every position afterwards; the window ends where the last press put it.

## 1.5.8 — December 22, 2026

### Fixed
- AI Usage keeps its accounts and settings when they include an account from a newer version of MacPocket, such as after a downgrade.
- Bluetooth Batteries no longer runs overlapping reads when you turn the module off and on while a read is in progress.
- Space Map’s duplicate search progress bar only moves forward.
- Fans return to the system when the fan helper is stopped, even if a manual speed was being set at that moment.
- System Data now shows the Homebrew cleanup size in the same units Homebrew prints, matching the Homebrew page.
- System Data no longer counts Homebrew’s install logs twice in its totals and cleanup plan.
- Network speed and totals no longer jump after a connection drops and comes back, and count very fast transfers in full.
- Night mode no longer freezes MacPocket for a moment when it is turned off while an external display is slow to answer.
- Clipboard History no longer crashes when its shortcut is used while no display is connected.
- System Data no longer offers the Ollama, Rancher Desktop or Podman folders for deletion as unexplained folders, also from a saved report.
- Power Center’s History keeps the next reading after a crash cuts the power log off mid-line, instead of losing it.
- Power Center’s History stops reading the Mac’s power log at once when you reload or leave it just as the read starts.
- Close Protection no longer cancels a new hold of ⌘W or ⌘Q when you switch from one shortcut to the other.
- SSH no longer copies the same imported backup again at every launch when an earlier backup import was interrupted.
- Turning off Window Layout now stops a window restore in progress, so no more windows are moved after the module is off.
- Turning off Menu Bar Organizer now stops its scan of the running apps' menu bar icons.
- System Data History keeps what the automatic scan and Shortcuts saved, and history erased by turning off Remember what changed stays erased.
- CPU, network and disk readings no longer spike right after a wake or a manual refresh, nor average network and disk over sleep.
- Window Switcher no longer freezes menus and other shortcuts while it takes Command-Tab over or gives it back, such as when an app in Exceptions comes forward.
- Window Layout shortcuts no longer freeze MacPocket while the app in front is not responding; repeated presses still apply in order.

## 1.5.7 — December 19, 2026

### Features
- Window Switcher switches to the first nine windows with the number keys 1–9, and each of those cards shows its number.
- Window Switcher moves the selection as you scroll over it, closes a window on a middle click and offers its actions on a right click.
- Window Switcher narrows its list to one app with the key shown in its hints, and to the desktops on screen or this display with Shift.

### Improved
- Window Switcher search lists the best matches first and finds apps by initials like vsc; Command Bar finds them by initials too.
- Window Switcher refreshes its list a few seconds after Spaces or windows change and after wake, so a quick switch right then no longer waits for a scan.
- Window Switcher reuses the previews of unchanged windows when it opens and refreshes them afterwards, so the large preview appears sooner.
- Window Switcher opens faster while App Freezer or another tool has paused apps, as it no longer waits on them while listing windows.
- Window Switcher lists windows with half as many Accessibility requests per window, so it opens faster when many windows are open.
- Window Switcher looks for native window tabs only in windows that can hold them, so it lists windows faster.
- Window Switcher captures the large preview only for the window you stop on while holding Tab, not for every window it passes.
- Task Manager spends less time on each refresh by naming processes without asking the disk for every one.

### Fixed
- Window Switcher goes back to the previous window when you switch again right after a switch.
- Window Switcher captures previews again at the larger size when a search leaves fewer, bigger cards, so they no longer look blurry.
- Window Switcher keeps the window you picked with the keyboard when a card slides under a resting pointer; hovering selects only after the pointer moves.
- Window Switcher shows a short message when it can’t bring the chosen window to the front, instead of leaving the reason in its settings.
- Window Switcher no longer shows an app again when you hide it from the switcher and then press Esc.
- Clipboard History leaves a link copied from an excluded app as it was, even with link cleaning on.
- Clipboard History keeps its saved items when saving to disk is turned off while the module is stopped.
- Close Protection counts a double press only within one app, so ⌘Q in one app and then in another no longer quits the second.
- Close Protection hides the press-again hint when key monitoring restarts, instead of leaving it on screen.
- Screenshot names its monthly Desktop folders 2026-12 in every region, instead of a Japanese or Buddhist year.
- Screenshot stops offering Undo for captures you deleted from the Trash after tidying the Desktop.
- Port Manager no longer lists a stopped container or server after Stop when an automatic refresh was running.
- Task Manager lists a process that replaced itself with another program under its new path and can end it.

## 1.5.6 — December 18, 2026

### Features
- Sound Output switches to your highest preferred speaker or microphone when devices connect, and can skip microphones you never use.
- The Bluetooth panel connects a paired accessory that is away in one click, and disconnects a connected one from its menu or the Stats Bar.
- Clipboard History adds a paste stack: copy several things, then paste them in the order you copied them, one per shortcut press.
- Clipboard history can pause for 15 minutes, 1 hour or the next copy, from the page, the menu bar, the panel or Shortcuts.
- The clipboard panel shows the selected item in full with ⌘Y: long text, a full-size image or every copied file.
- Clipboard History shows copied keys and tokens masked, never saves them to disk and removes them after 2 minutes.
- Keep Awake adds 15 minutes or an hour to a running timer from Power Center, Overview and the menu bar, without stopping it.
- Shortcuts can keep the Mac awake for a number of minutes or until stopped, stop it again, and open Task Manager or Homebrew directly.
- Settings › Shortcuts lists every MacPocket shortcut by tool, warns when keys are shared or taken by macOS, and opens where each is set.
- The menu bar panel can show an Audio tab to switch the output, mute the microphone and set the volume of three apps.
- Task Manager can notify you when a process finishes: choose Notify When Finished from its right-click menu, and the notice says how long it ran.
- Practical Tools has a Contrast Checker that measures the WCAG ratio of two colors and marks the AA and AAA thresholds.
- Practical Tools has a Regex Tester that lists matches and groups as you type and stops patterns that run too long.
- Task Manager has an optional Folder column with each process's working folder, so two `bun` or `node` processes can be told apart by project.
- Task Manager's right-click menu copies a process's full command line and opens its working folder in your terminal or editor.
- Task Manager ends the selected process with Delete (Option-Delete forces it), and its right-click menu copies the program's path.
- An optional setting notifies you when a build, test or package install started in a terminal finishes after running for two minutes or more.
- Screen Recording records the microphone you choose and says when microphone access is off instead of starting without your voice.
- Grab from Screen adds a ruler that measures the gap between edges around the pointer, or a dragged area, in points and pixels.
- Screenshot can move captures older than 1, 3 or 7 days off the Desktop into monthly folders or the Trash, with Undo.
- Settings › General shows how much memory and processor MacPocket itself uses, and how many modules are on.
- Tools you star get their own Favorites section at the top of the sidebar, in the order you starred them; drag to reorder.
- Simulators take a light and a dark screenshot of a device in one step and put its own appearance back afterwards.
- Startup Items shows who signed each program and can list only unsigned programs, scripts, unusual folders and leftovers.
- The stress test keeps its last 10 results across restarts, and each one can be copied with its stability, bad reads and hottest reading.
- Weather shows temperature, wind, pressure, rain and visibility in your region's units or a chosen system, and the hourly forecast shows the chance of rain.
- Window Layout puts windows back where they were for the connected displays when a display is plugged in or out, or saves and restores them on request.
- Right-clicking a menu bar item offers Window Layout's size presets for the window in front.
- Window Layout resizes the front window to an exact size such as 1280 × 800 or your own, by shortcut or from its page.

### Improved
- Connection diagnosis spots networks that want a sign-in, tries a second provider before calling the internet down, and flags slow or rewritten name lookups.
- Fan controls show the speed a fixed setting asks of each fan and offer Quiet, Balanced and Cool temperature curves.
- Ports and Projects offer Open for any local server in a project that returns a web page, and name Uvicorn, Gunicorn, Laravel, Hugo, Phoenix and Spring Boot.
- First run asks what you will use MacPocket for, asks only for the permissions those tools need, and ends with your live shortcuts.
- Practical Tools’ timestamp converter reads a millisecond timestamp with seconds chosen, says so, and accepts a decimal comma.
- Task Manager's footer shows rows and processes as one short count, with what could and couldn't be read in its help tag.
- Sleep Blockers in Power Center has a Stop button on MacPocket's own Keep Awake rows.
- The Command Bar opens sooner with a long clipboard history and keeps up with typing.
- MacPocket takes about 60 MB less disk space, and each update downloads about 9 MB less.
- With several displays, area and window screenshots freeze every display at the same moment and show the selection sooner.
- A saved screenshot no longer stays in memory after its preview closes; pinning the last capture reads it from its file.
- Adding, removing or pinning Shelf items checks only new files, so files on a sleeping or network disk no longer make the Shelf stall.
- Volume Mixer stops reading audio apps every second while its page is closed and no app’s sound is being changed.

### Changed
- Keep Awake offers one display choice, stays on, turns off after a few idle minutes or follows macOS, instead of two switches that could contradict each other.
- Weather units now follow your region, so US users see °F and mph; Settings can set Metric or US instead.
- Health shows its verdict and the issues without a 0–100 score, and its menu bar item counts the issues that need attention.
- Applications › App Leftovers moves the chosen items to the Trash instead of deleting them for good, and names each item it could not move.
- System Monitor's first tab is called Overview, like the first tab of every other page.
- Night mode looks for a full-screen video only once the evening transition starts, so by day it shows Day instead of Paused while a video plays.

### Fixed
- Projects no longer counts branches merged by squash or rebase as branches to push; they get their own merged-branches badge.
- A drive whose APFS volumes share one container shows its size and free space once instead of once per volume.
- The Disk Cleaner’s Automation tab shows what the last automatic clean did, failures and rows skipped for an open app included, even with notifications off.
- Bluetooth Batteries says Bluetooth is off, with a way to its settings, instead of saying no device is connected.
- Disk Cleaner closes the open confirmation when you rescan or hide one of its rows, instead of deleting only part of what you confirmed.
- Disk Cleaner, the automatic cleans and Shortcuts no longer remove the same item at once; the later one skips it instead of reporting a failure.
- Disk Cleaner deletes nothing when another drive with the same name is mounted where a scanned folder was, and says so.
- Disk Cleaner reports a folder it cannot open as a permission failure, instead of saying there was nothing left to remove.
- Clearing the clipboard after a set time no longer empties a later copy that the history skipped, such as a password copied while an image was saved.
- Removing coding session logs keeps sessions changed in the last 24 hours, so a session open in a terminal can still be resumed.
- Disk Cleaner no longer credits a cleaning command with more freed space than its item held when macOS frees space elsewhere at the same time.
- Disk Cleaner reports the space a cleaning command really freed, instead of saying it freed nothing when the disk reading lags.
- Displays puts back each screen’s own mirroring when a mirroring change is not kept, instead of mirroring every screen.
- Download is blue and upload orange on every page and in the menu bar panel; upload is no longer red, which read as an error.
- Drive cards show free space as Finder does, purgeable space included, agree with Overview, and suggest the cleaner only when the bar turns orange.
- A refused eject says why macOS refused, points at Spotlight or Time Machine when no app holds the disk, and clears once the blocking app quits.
- Eject gives up after a minute when macOS never answers, says the disk may still be mounted, and keeps listing drives.
- Task Manager shows long process names in full instead of cutting them at 31 characters, and shortens names that don't fit in the middle.
- Health says Attention when one issue needs it, instead of Healthy next to that issue.
- Removing a Homebrew app whose uninstall needs the administrator password asks for it in MacPocket instead of failing.
- Removing an app uses Homebrew only for the copy Homebrew installed, so a hand-installed copy with the same name no longer removes the other one.
- Removing an app reads Homebrew’s list again first and stops with a message when it cannot, instead of leaving a cask record behind.
- Installer files no longer lists encrypted or mounted disk images, and names the files before deleting them.
- Installer files says when Downloads or Desktop could not be read, instead of reporting that there is nothing there.
- Internet Control’s rule for a signed app also covers the app’s own helper processes, where Electron and Chromium apps do their networking.
- Internet Control applies changed rules to new connections while the filter is on, without turning it off and on.
- Leftovers keeps moving the selected items to the Trash when you switch tabs, and a stopped move says how many were not moved and keeps them selected.
- Window Switcher's appearance choice says Light instead of On, and a booted simulator is marked Running instead of On.
- Maintenance asks for the administrator password in its own prompt, can stop those steps, shows why one failed and records a stop as stopped.
- Maintenance keeps a run going when you open another tool: its results and last-run dates are saved, and a second run can't start meanwhile.
- Maintenance’s “Verify Startup Disk” checks the volume your files are on, not the sealed system snapshot.
- The note that a module must finish its work before it can be turned off now goes away once that work ends.
- Night mode puts the warm colors and software dimming back on external displays after the Mac or a display wakes from sleep.
- The menu bar, Overview and Network pages write decimals and percentages in your region's format everywhere, instead of mixing "1.8 MB/s" with "54,77 GB".
- Menu Bar Organizer keeps its controls usable when apps quit, and no longer re-lays out the menu bar under an icon you are moving.
- When macOS refuses to show a hidden icon, Menu Bar Organizer says so instead of suggesting a list refresh that cannot help.
- Menu Bar Organizer moves the right icon of an app with two icons of the same name and no longer reports a successful move as failed.
- Menu Bar Organizer keeps listing a slow app's icons and names the apps that did not answer; one stalled app no longer holds up the list.
- Overview leaves no empty space in its last row when Clipboard History is off: the last tile spans the free columns.
- Pages highlight one action at a time and header buttons share one style and title-case wording, such as Scan Again and Try Again.
- Tab bars stay in place when you switch tabs, also on pages whose tabs have subtitles of different lengths, such as Network.
- Port Manager, Traffic, Power Center and stop messages show process IDs as plain numbers (99300, not 99.300), the same as Task Manager.
- Power Center's scheduled events list the same schedule as Power Schedule, without system timers or passed events, and Edit opens Power Schedule.
- Disk Cleaner sizes SwiftUI preview devices by what simctl deletes, and lists their misnamed Shortcuts data folder as a row to review.
- Task Manager shows each process's memory footprint, the same measure as the Memory card, instead of resident memory that left out compressed and swapped pages.
- Task Manager's System scope lists root's and other accounts' processes, and a Type column replaces the status that always said Running.
- With more than one display, the hold-to-quit message appears on the screen with the pointer instead of always on the main one.
- Screen recording no longer stays on “recording” or “saving” when macOS stops it (Stop Sharing, a display unplugged) or the file never reports done.
- Screenshot history tiles offer their actions in a right-click menu and to VoiceOver, not only on hover.
- Sidebar and Command Bar search find the System Monitor tabs, the task manager among them; the sidebar also finds Power Center by words like battery.
- The “Clean Safe System Data” shortcut records what it removed in History, names items it could not remove and no longer counts the Trash as freed.
- The “Clean Safe System Data” shortcut removes nothing when the scan could not finish.
- Power Center counts sleep blockers by process in its header and on Sleep Blockers alike.
- System Monitor's split-scene count shows the growth over the minute the chart shows, not over the last few minutes of samples.
- SSH Manager reads single quotes and backslash escapes in the config as ssh does, so quoted aliases and paths with spaces or # show correctly.
- SSH Manager quotes a value with an apostrophe or quote when saving, so ssh no longer rejects the file with invalid quotes.
- SSH Manager resolves ${HOME} in IdentityFile instead of warning about a missing key.
- Fixing a key’s permissions from SSH’s host editor clears its warning at once and keeps a read-only key read-only.
- SSH’s permission check follows ssh’s own rules: it checks a symlinked config’s target and Include files, and no longer flags a readable or root-owned config.
- SSH’s connection test no longer fails hosts with a RemoteCommand, clashes with an open session’s port forwards or runs a host’s LocalCommand.
- The health verdict warns about swap only while the Mac is actually swapping, not for days after one heavy build left swap in use.
- VoiceOver names each tab bar by what it switches, such as Appearance or Filter, instead of calling every one Modules.
- The temporary files clean keeps folders holding a running app's socket, however long the app has been open.
- When removing an app leaves some files behind, the message names each file next to its reason.
- USB & Thunderbolt no longer warns about a slow cable for USB 2 flash drives and card readers, which run at that speed on any port.
- Volume Mixer keeps an app’s sound in step with its video after a busy moment instead of letting it lag for minutes.
- Volume Mixer lists Safari and other apps that play sound through a system helper, so their volume can be changed.
- What's New offers an Open button for Developer, Weather, AI Usage, Disk X-Ray and Uninstall notes, as it does for other areas.
- Window Switcher takes ⌘Tab back by itself after MacPocket was briefly busy, and says so when it has to leave ⌘Tab to macOS.
- A Magic Keyboard, Trackpad or Mouse on its cable keeps the name you gave it, and shows no charging bolt once its battery is full.
- Volume Mixer’s Refresh button no longer flickers while the page is open.

### Removed
- System Monitor's memory card no longer offers Clear Cache; it says what helps under memory pressure, and Maintenance still has Free Up Memory.

## 1.5.5 — December 18, 2026

### Features
- When the startup disk runs low, Overview suggests moving large developer caches to an external drive and opens Storage Location with the largest ones named.
- The menu bar’s power panel and Overview say when the fans are set manually, and the panel can return them to the system in one click.
- A Stats Bar item’s right-click menu pauses or resumes monitoring and opens that item’s options on the Stats Bar page.
- The Developer page has a Containers tab: Docker, OrbStack and Colima containers by compose project, with ports, CPU, memory, start, stop and logs.
- Security Status in Tools shows FileVault, the firewall, updates, remote access and Time Machine backups, each with what to do next.
- Command Bar pastes a clipboard item as plain text with ⌥↩, shows an app in Finder with ⌘↩, and runs a listed result with ⌘1–⌘9.

### Improved
- Practical Tools’ JSON formatter says on which line and column the JSON stops being valid.
- Port Manager shows the container and compose project behind a port Docker or OrbStack holds, and Stop stops only that container.
- Typing stays quick while Close Protection is on: key presses no longer wait for MacPocket when it is busy.
- Storage Location shows how much of a long move has been copied and can stop it, removing the partial copy and leaving the setting unchanged.
- Manual fan speeds keep a steady hold while MacPocket runs in the background with its window closed.
- Power Center warns when “Keep the display on too” stops the display from turning off when idle, with a button to turn it off.
- While monitoring is paused, menu bar items that show live readings are dimmed, so frozen numbers no longer look current.
- Removing the checked apps can be stopped; the apps not reached yet stay installed and checked.
- Clipboard History prepares copied images in the background, so copying a large screenshot no longer makes MacPocket stutter.
- Clipboard History’s list and panel stay smooth when the history holds very long copied texts, such as whole log files.
- Dock Previews use less CPU while the pointer moves: the Dock’s position is no longer read on every mouse move.
- Power Center shows the fan speeds once, in the fan card, and asks the helper for them only while a manual fan profile is on.
- Scrolling and mouse buttons stay smooth while MacPocket is busy: the mouse button and wheel settings no longer wait for it.
- Power Center’s History reads the Mac’s power log several times faster.

### Changed
- Clipboard History also limits the memory it uses: past 64 MB of text, or 256 MB of images when not saved to disk, the oldest unpinned items go.
- The update notice in the sidebar and menu bar panel no longer adds a note about Keep Awake.

### Fixed
- The right-click menu’s quit command reads “Quit MacPocket” in English and uses the same Turkish wording as the panel.
- AI Usage keeps showing a Claude account's limits when the usage reply has one entry it cannot read, and lists two limits with the same name separately.
- AI Usage shows the pace forecast for Antigravity's five-hour and weekly limits, and colours their five-hour limits like other session limits.
- AI Usage names a limit it does not know yet by the provider's own label instead of calling every such limit "Other limit".
- AI Usage settings say when notifications are turned off for MacPocket, with a button to System Settings, instead of quota alerts stopping silently.
- AI Usage reads a quota again right after its limit resets, and drops the alarm colour of a value whose window has already ended.
- AI Usage retries within a minute after a network failure, for example after waking from sleep, instead of waiting for the full refresh interval.
- AI Usage no longer leaves an account unread for a whole interval when accounts or settings change while it is reading.
- AI Usage shows each account's quota as soon as it arrives instead of waiting for the slowest account.
- AI Usage says when a rate-limited account is tried again, and the Refresh button's tooltip says when a press will next send a request.
- App Freezer resumes the apps it froze right away when MacPocket crashes or is force-quit, instead of at its next launch.
- Benchmark no longer adds the startup disk to your disk choice while an external drive is unplugged, so the drive stays the one that is scored.
- Benchmark history tries a failed load again on the next visit, names what failed, and says where an unreadable history file was moved instead of replacing it.
- The Stats Bar's Bluetooth module keeps a Logitech device's last level when it misses one reply, instead of showing it as unknown for five minutes.
- The Stats Bar's Bluetooth module shows two Logitech devices of the same model with their own levels.
- The Stats Bar's Bluetooth module no longer stops updating until relaunch when a Logitech device stops answering mid-read.
- Opening the Bluetooth list while a background refresh runs now still reads AirPods and other accessories afresh once that refresh ends.
- The Stats Bar's Bluetooth module reads AirPods and other accessories' levels in every language's percent format, such as "85 %" in French or German.
- Clipboard History’s timed clear no longer empties a newer copy that the history did not keep, such as a very large text or image.
- Clipboard History says when macOS blocks clipboard reading or asks before every read, and links to the setting, instead of silently recording nothing.
- Clipboard History credits a copy to the app that made it when that app says so, so excluding a menu bar password manager works.
- Clipboard History skips KeePassXC, Proton Pass, NordPass and LastPass copies, also for people who saved their exclusions before.
- Clipboard History no longer keeps the short-lived copies that text expanders such as TextExpander, TypeIt4Me and Typinator make.
- Close Protection no longer quits an app when ⌘Q was let go before the hold finished while MacPocket was busy.
- Command Bar lists your apps as soon as it opens, also when its app list is being read again, so a quick search finds them.
- Command Bar pastes a clipboard item into the app you were in even when it takes a moment to come forward, and says why when it can’t.
- Storage Location moves a cache again after an undo, and offers to trash a folder left on the drive instead of failing with "folder not empty".
- Storage Location keeps showing a running move, undo or deletion after you switch pages, and shows its result when you come back.
- Storage Location shows a tool whose setting could not follow the drive, and warns when its record of moved tools cannot be read.
- Storage Location's undo checks the startup disk's free space before copying archives or models back, instead of filling the disk.
- Disk Cleaner keeps DerivedData, the Swift caches and the Bun and Deno caches while a build or install that uses them runs.
- Disk Cleaner keeps Android Studio’s caches while Android Studio is open.
- Disk Cleaner marks command rows such as Docker prune as deleted for good in Move to Trash mode, and Return no longer confirms them.
- Disk Cleaner no longer reports command rows as moved to the Trash after they ran.
- Dock Previews says so when an app refuses to quit or hide, instead of closing as if it had worked.
- When the Mac runs too hot for manual fan speeds, the fans go back to the system until it cools down and then your fan profile applies again.
- A manual fan profile applies again as soon as MacPocket opens, instead of later when Power Center or a network scan first runs.
- Task Manager shows when forgotten process warnings are paused, with Resume, and the pause clears itself when its time is up.
- Forgotten processes take back the “will be stopped” notification when the automatic stop is called off by a pause, a drop in load or a policy change.
- Hidden Settings warns before Apply that restarting Finder closes its windows and may stop copies in progress.
- Homebrew Discover keeps its package descriptions after you switch sections quickly or press Return on the same search.
- Homebrew's package details show the latest version with its revision, so an up-to-date package no longer looks older than the latest.
- Homebrew's Refresh reads Configuration and the download cache size again, keeps the newest lists when reads overlap, and stays busy until all of them end.
- Homebrew no longer shows a cleanup preview or doctor report that was started before an update or another change finished.
- Hosts File keeps unsaved edits when you switch to another Network tab or page and come back.
- Hosts File no longer overwrites lines another app added after the page opened; it asks whether to load them or save over them.
- Keep Awake automation starts when its conditions are met instead of reporting a locked session while you are working.
- Local Network’s new-device notifications no longer list every device on a network the Mac joins for the first time, such as an office or café.
- Local Network forgets unnamed devices not seen for 30 days, so changing private Wi-Fi addresses no longer pile up.
- Leftovers no longer offers to delete shared macOS settings such as Mail’s and Find My’s, or files whose name isn’t an app’s bundle ID.
- In English, the Stats Bar preview and the simulator appearance menu offer “Light” instead of “On”.
- While monitoring is paused, the menu bar panel’s process lists say so and offer Resume instead of measuring forever.
- The Clock panel labels a world clock Tomorrow or Yesterday whenever its date differs from this Mac’s, not only 24 hours apart.
- Cancelling a Menu Bar Organizer move, or a move macOS interrupts, puts the icon back where it was instead of dropping it halfway.
- Menu Bar Organizer no longer lists or counts hidden-group apps that have no menu bar icon.
- Outage notifications now notice when Wi-Fi stays joined but the internet is down, not only when the link drops.
- Putting the Mac to sleep and waking it no longer records an outage or sends a connection notification.
- Port Manager with UDP shown no longer lists the temporary client ports of mDNS and QUIC as services open to the network.
- Port Manager lists UDP ports when Show UDP too is turned on during an automatic refresh, instead of keeping the old list.
- Power Center’s sleep history no longer shows a 0% charge on every row of a Mac without a battery.
- Power Center’s 24-hour sleep and wake counts stay the same whichever filter the history list uses.
- Power Schedule drops a one-time event from its list once it has happened, and its relative times stay current.
- Task Manager no longer folds tools shipped inside an app, such as Xcode’s git, into one row when that app isn’t running.
- Task Manager’s busiest CPU and memory buttons select the process and scroll to it, even when the list is sorted by another column.
- Quit in Task Manager asks apps to quit, so they can offer to save open documents; Force Quit stays a separate choice.
- A process stopped in Port Manager no longer leaves its message in Task Manager or the menu bar, and the reverse.
- Stopping a process no longer adds extra points to the CPU and memory charts while it waits for the process to exit.
- Quick Actions says Finder is still emptying a large Trash instead of reporting that the action was stopped.
- Grab from Screen reads text in your other languages too, such as German or French accents, instead of only Turkish and English.
- Reset All Settings no longer opens the setup assistant again or clears histories, and an imported settings file no longer brings another Mac's histories.
- Space Map keeps a folder when files inside it changed after the scan, instead of deleting work that was never in the confirmed size.
- Space Map never offers a copy in the Trash as a duplicate, and keeps a copy outside cache folders by default.
- Space Map keeps a file’s other copies when the kept copy was edited, moved or deleted after the scan.
- Space Map says how many items it could not remove and names them with their reasons, instead of repeating up to three bare reasons.
- Space Map says nothing was removed when the selection changed while the identity prompt was open.
- Speed Test shows responsiveness for sequential, download-only and upload-only runs instead of “—”.
- SSH Manager adds a new host above any wildcard block that also matches it, such as Host * !bastion or Host *.internal, so its settings take effect.
- SSH Manager warns when an earlier wildcard block or the top of the file overrides a host’s setting, because ssh uses the first value it finds.
- The stress test no longer records frozen temperature, fan and power values as live while monitoring is paused.
- The System Data widget updates right after a scan or cleanup, its small size shows when the numbers were measured, and its empty state names Disk Cleaner.
- Log out, restart and shut down are no longer held up by MacPocket: a benchmark or recording stops, other operations get 10 seconds to finish.
- “Stop and Quit” during a benchmark quits MacPocket without cancelling a logout, restart or shutdown.
- Network Traffic keeps an app’s rate and total when one of its connections closes, instead of showing “—” and starting its total over.
- Network Traffic no longer counts traffic between programs on this Mac (localhost), such as an editor’s language server, as download and upload.
- Removing an app asks for the administrator password for a folder it could only partly delete, instead of saying the folder changed since the scan.
- Remove Completely always asks first, even after “Don’t ask again” was chosen for removing selected items.
- Removing an app completely keeps the app when its background services in /Library can’t be removed, so they don’t keep failing without it.
- A failed app removal no longer shows a green result card saying items were moved to the Trash.
- Removing an app completely leaves folders matched only by its name, such as the Homebrew command’s cache, and marks them for you to check.
- Removing one of two copies of an app leaves the settings and data the other copy uses, and names that copy.
- Weather from Open-Meteo and Tomorrow.io shows sea-level pressure like the other sources, so the value no longer jumps when you change the source.
- Weather from Open-Meteo uses the place’s own time zone, so hours and days are right even when the saved place has the wrong zone.
- Weather dims a forecast that could not be refreshed and says when it was updated; after six hours the menu bar drops its condition symbol.
- Wi-Fi’s channel advice on a 40, 80 or 160 MHz network compares whole channel blocks, so it no longer suggests a channel inside the current, equally busy block.
- Window Layout keeps a window with a minimum size on screen, against the edge it was sent to, instead of pushing part of it off the display.
- Window Layout places windows at the right size and position while VoiceOver or another assistive app is on.
- Window Switcher, Dock Previews and Command Bar resume an app frozen by App Freezer before bringing its window forward, so switching to it is quick.

## 1.5.4 — December 18, 2026

### Features
- Homebrew’s Discover lists the most installed packages of the last 30, 90 or 365 days.
- When an update is available, Settings and the update alert link to that version’s changes on the website.

### Improved
- Homebrew’s Updates section has Check for Updates, which refreshes the package lists so new versions show up without going to Overview.
- Weather tries again a few minutes after a failed update instead of waiting an hour.

### Changed
- Help › MacPocket Help opens the MacPocket website in the app’s language instead of the README on GitHub.
- What's New lists each change on its own line under Features, Improved, Changed or Fixed, without the name of its area in front.

### Fixed
- The Go menu lists Benchmark and Developer too.
- Homebrew’s Discover finds newly added packages after Check for Updates, a new tap or a scheduled automatic update.
- Homebrew’s Doctor report clears after a repair or another change instead of offering the same fix again.
- Homebrew’s Updates list refreshes after a scheduled update that upgraded nothing.

### Removed
- Settings › Monitoring no longer lists Task Manager’s User and Threads columns; Task Manager’s Columns menu shows them.
- Settings › Appearance no longer repeats the Liquid Glass note in a second Materials section.

### Security
- Homebrew’s popular list, Weather and the public IP lookup stop a download as soon as it passes its size limit.
- Weather requests give up after 30 seconds and never keep credentials or cookies.

## 1.5.3 — December 17, 2026

### Features
- **Developer:** Homebrew’s Discover lists the most installed packages of the last 30 days, marks the installed and outdated ones, and installs or updates them.

### Improved
- **Developer:** The Homebrew tab uses the full page width, keeps its search in the page instead of the toolbar, and opens on the section you used last.
- **What's New:** Changes are grouped by area, each area named once with its changes on their own lines below it.

### Changed
- **Updates:** Update downloads and installs the newest release in one click and relaunches; nothing is staged in the background.

### Fixed
- **Updates:** Check for Updates always finds the newest release, even after an earlier version was found but not installed.
- **What's New:** The window opens after restarting into an update even when that release only has fixes.

## 1.5.2 — December 17, 2026

### Features
- **Weather:** The menu bar item can show the city after the temperature, such as “18° İzmir”.
- **Weather:** A colorful weather symbol option draws the sun yellow, rain blue and snow cyan, readable on light and dark menu bars.

### Fixed
- **AI Usage:** A Claude profile whose folder is gone says “Profile folder not found” instead of asking you to sign in.
- **AI Usage:** That account’s card offers Remove Tracking; nothing is removed on its own, as the folder may be on an unmounted disk.
- **Weather:** The menu bar item is as wide as its text, without an empty gap beside the temperature.
- **Weather:** Places are named as you know them, such as “İzmir” instead of “Izmir İzmir Türkiye”.

## 1.5.1 — December 16, 2026

### Features
- **Developer:** The Homebrew tab finds and installs packages, changes Homebrew settings and taps after showing the line, and updates chosen packages on a schedule.

### Improved
- **Developer:** The Homebrew overview shows updates, Doctor, reclaimable space and services at a glance, lists unneeded formulae and exports a Brewfile.
- **Developer:** Homebrew lists packages and services in tables, runs Doctor’s repairs in place and says how each step ended, with brew’s output under Details.
- **Stats Bar:** Symbols match macOS’s own menu bar items in size and weight in every style, so wide ones like the Keep Awake cup are no longer small.

### Changed
- **Developer:** Homebrew always lists casks that update themselves, leaves out casks without a version, and calls its check Doctor.
- **Developer:** Homebrew steps that need an administrator password ask for it in MacPocket instead of sending you to Terminal.
- **Stats Bar:** A graph, gauge, bar, pie, ring or cores item uses its graphic as its icon and no longer draws the module symbol beside it.

### Fixed
- **Developer:** Casks from a third-party tap show their update in Homebrew’s installed list.
- **Developer:** Homebrew’s last update time shows again with Homebrew 7.
- **Developer:** Upgrade All in Homebrew upgrades only the packages it lists.
- **Developer:** Homebrew’s cask list no longer turns up empty after a formula filter was chosen.
- **Developer:** Homebrew says when no formula or cask is installed instead of asking to change the search.
- **Developer:** VoiceOver says whether a Homebrew update is for a formula or a cask.
- **Tools:** Starring a tool no longer removes the favorites of tools whose module is off.
- **Network:** Turning the Network module off while offline and on again later no longer records the time in between as an outage.
- **Audio Output:** After a muted microphone was unplugged and not reconnected, unmuting another microphone no longer reports that the microphone has not been put back yet.
- **Text Snippets:** The Shortcuts action that turns snippets on or off no longer undoes excluded apps imported or reset while the module was off.
- **Mouse:** The double-click filter times clicks with the system clock rather than the click's own timestamp, so the chosen window holds on every Mac.
- **Stats Bar:** A value sits right after its symbol, so the weather item no longer leaves a wide gap before the temperature.
- **Stats Bar:** Keep Awake while off shows its cup centered in every style, without empty room, an empty ring or an empty bar.

## 1.5.0 — December 16, 2026

### Features
- **AI Usage:** Each limit and account can be hidden from the menu bar, the panels or both; the menu bar value can show a chosen limit.
- **Audio Output:** A shortcut, a button and a Shortcuts action mute the microphone, with an optional menu bar icon while it is muted.
- **Audio Output:** Apple Music can be quit as soon as the play key, headphones or a Bluetooth device open it by themselves.
- **Close Protection:** Chosen apps can quit when their last window is closed.
- **Developer:** A new Homebrew tab upgrades, pins and removes packages, manages services and previews cleanup, one change at a time with live output.
- **System requirements:** MacPocket runs on macOS 26 Tahoe as well as macOS 27.
- **Modules:** A module that is off disappears from the whole app and stops loading; presets, categories and one-step undo in Settings › Modules.
- **Mouse:** Trackpads and mice each get their own scroll direction, natural or standard, also on the Trackpad page; Magic Mouse counts as a mouse.
- **Mouse:** An optional double-click filter ignores the extra click a worn button sends right after a click.
- **Stats Bar:** Each item shows any mix of its icon, label and value, with its own symbol from a searchable picker and its own short label.
- **Stats Bar:** An item can appear only while the network or disk is busy, or only while its value is past the warning threshold.
- **Text Snippets:** A new tool turns a short trigger typed in any app into full text, with date, time, clipboard and caret placeholders.

### Improved
- **Stats Bar:** Items can put the icon after the value, use tighter spacing with narrow digits and show network speeds in bits; one item's look applies to all.
- **Audio Mixer:** While apps play short sounds, the mixer uses 5 ms of CPU every two minutes instead of 815 ms.
- **Power Center:** Saving each minute’s battery reading no longer copies the whole two-week history, up to 3.5 MB, every minute.
- **Local Network:** Opening the page peaks at 99 MB of memory instead of 141 MB, and the app keeps 10 MB less afterwards.

### Changed
- **Mouse:** "Reverse vertical scrolling" is now the mouse's scroll direction; a reversed wheel scrolls as before, and a Magic Mouse is now reversed too.

### Fixed
- **Interface:** With “Show the main window at launch” off, the window no longer opens after a restart or crash that happened while it was open.

## 1.4.4 — December 15, 2026

### Features
- **Network:** The Overview tab checks the connection when it opens and shows the Wi-Fi link, addresses, DNS servers, live traffic and outages.
- **Developer:** A new Toolchain tab shows the installed Xcodes, the selected toolchain and Swift version, and checks the PATH a new shell gets.
- **Developer:** Simulators take screenshots and screen recordings to the Desktop, switch between light and dark, and set a simulated location.
- **Developer:** Projects shows each repository's commit email and signing, takes your own folders, and stops a development server from its row.

### Improved
- **Developer:** Storage Location measures a drive’s write speed once per launch instead of on every visit.
- **Developer:** Refresh on Simulators shows progress, and an action rereads only the apps of the device it changed.
- **Accessibility:** AI Usage and Weather text uses the system text styles, and storage, device and quick action colors stay readable in both appearances.
- **Tools:** Network Traffic, Wi-Fi, Port Manager and disk health readings pause while the window is hidden; settings and permission checks run less often in the background.
- **Performance:** Monitor brightness and volume, clipboard image thumbnails and the clock popover no longer hold up the app while they work.

### Fixed
- **AI Usage:** The menu bar item names each account by its own part (“work”, not “Claud”) and stays readable on the dark bar and its preview.
- **Developer:** A project read cut short is no longer remembered as the project’s state.
- **Developer:** Projects says once that git is missing instead of marking every repository unreadable.
- **Developer:** Projects searches a symlinked project folder and says when the search hit its limit or could not read a folder.
- **Developer:** Searching Projects finds names with I and İ in Turkish too.
- **Developer:** Storage Location shows only its latest load, so a slower earlier one no longer overwrites it.
- **Developer:** Storage Location shows a drive plugged in while the page is open.
- **Developer:** The result of a simulator action stays above the list until you close it; a success clears itself.
- **Developer:** Simulators and Projects say when an app list, Simulator, an editor or a push payload fails instead of doing nothing.
- **Language:** Times such as “last week” follow the language chosen in MacPocket instead of the system language.

## 1.4.3 — December 12, 2026

### Features
- **AI Usage:** A signed-in Google Antigravity account is tracked without setup, with its 5-hour and weekly limits for each model group.
- **AI Usage:** Every Claude profile and Codex account signed in on this Mac is tracked without setup, and expired Claude sessions renew in the background.
- **AI Usage:** Tracks GLM (Z.ai) coding plan quotas with an API key that stays in the Keychain.
- **AI Usage:** Each limit shows the time until it resets and whether the current pace lasts until then.
- **AI Usage:** An optional notification tells when a limit that reached the critical level has reset.
- **Stats Bar:** The Power popover shows the battery's maximum capacity and cycle count on Mac laptops.
- **Stats Bar:** The Network popover shows the Wi-Fi network, channel, band and link rate, and optionally the public IP address.
- **Stats Bar:** The Disk popover lists the processes reading from and writing to the disk the most.
- **Stats Bar:** An optional notification warns when a temperature sensor reaches the Power item's critical limit.

### Improved
- **AI Usage:** The panel shows each account in its own card, and a session that cannot be renewed says what to do.

### Changed
- **AI Usage:** AI Quotas is now called AI Usage.

## 1.4.2 — December 10, 2026

### Features
- **Overview:** The CPU tile shows a bar for each core under its graph: performance and efficiency cores in their own colors, labeled P and E.
- **Overview:** Power and Heat, the one place for temperatures, leads with the hottest sensor and its recent curve, followed by fan speed, battery and power draw.
- **Overview:** The Disk tile shows how full the disk is as a ring that turns orange, then red, as space runs low, with live read and write speeds beneath.
- **Overview:** New GPU and Connection tiles show GPU load, the network link, internet access, VPN and Wi-Fi signal.
- **Overview:** Quick Settings turns stats bar modules on or off with checkboxes, and keeps hidden files and window layout in its menu.

### Improved
- **Overview:** Memory names its pressure and swap, and System shows all three load averages and when the Mac last started.
- **Overview:** Each tile has its own color, and Network shows download in green and upload in red side by side, each with its arrow, above the session totals.
- **Overview:** Warning levels are spelled out in words beside their colors, and each tile offers its page from a secondary click.
- **Liquid Glass:** Search fields and buttons inside popovers and glass panels use plain fills, so glass no longer sits on glass.
- **Liquid Glass:** Text on floating panels and HUDs uses full-contrast colors, so it stays readable over bright backgrounds.
- **Liquid Glass:** Floating panels and HUDs share one corner radius, and the screenshot thumbnail's corners follow its card.
- **Liquid Glass:** With Reduce Transparency on, the tab selection and the window switcher keep their glass, which macOS frosts, instead of turning flat.
- **Liquid Glass:** The Hidden Settings apply bar appears and disappears with the glass materialize effect, also when Reduce Motion is on.
- **Command Bar:** The panel is drawn with Liquid Glass like the other floating panels, and follows the Liquid Glass setting.
- **Dock Previews:** The panel is drawn with Liquid Glass like the other floating panels, and follows the Liquid Glass setting.
- **Applications:** Remove…, Delete Permanently… and Remove Completely… are red, plain buttons rather than prominent ones, so a destructive action never looks like the main one.
- **SSH Manager:** File banners above the host form are tinted cards rather than glass.

### Changed
- **Overview:** The header badge speaks up only for critical problems, such as a nearly full disk or overheating, and otherwise says everything looks good.

### Fixed
- **Forgotten Processes:** A Claude Code or Codex session in a terminal is never stopped with the builds and tests it started; only that work is.
- **Forgotten Processes:** Work in a terminal tab you typed in during the busy window is no longer listed as forgotten.
- **Forgotten Processes:** A finding is named after what uses the CPU and says where it runs and when you last typed in its terminal.
- **Forgotten Processes:** The Stop confirmation says how many processes stop, names the main ones, and says when work in a terminal tab ends.
- **Forgotten Processes:** Stopping work in a terminal, an agent session or an app always asks first; notifications no longer offer Stop for it.

### Removed
- **Overview:** The Network Speed and Cleanup tiles are gone; the speed test and Disk Cleaner stay on their own pages.

## 1.4.1 — December 10, 2026

### Fixed
- **Disk Cleaner:** Shrink and Archive are no longer offered for an app's own folder or for Android emulator devices, which may be written to at any time.
- **Disk Cleaner:** Shrink compresses the other files in a folder when one file's name is too long, and when it stops partway it shows what it already saved.
- **Disk Cleaner:** Old system logs are shown with what to do instead of a removal that could never succeed.
- **Developer:** Moving a tool again after an undo never uses an older copy left on the drive, so deleting the old copy can no longer remove newer files.
- **Developer:** Undo with copy back reports an error when the drive’s copy is missing, instead of reporting success with nothing copied back.
- **Developer:** A `~/.zshenv` whose MacPocket block lost its begin or end line is left untouched and reported, instead of losing the lines in between on the next change.
- **Developer:** Deleting an old copy that is stopped partway is no longer recorded as done.
- **Fan control:** A fixed or temperature-based fan profile is applied again if macOS took a fan back.
- **Fan control:** When the fans stay with macOS, for example after the Mac got too hot, the reason is shown in words.
- **Keep Awake:** The battery limit still ends the session while monitoring is paused or a benchmark runs.
- **Power Center:** It stops polling while the window is minimized or covered.
- **Power Center:** Temperature, voltage and fan values follow the app language, and Maximum capacity matches System Settings.
- **Clipboard:** Images copied from apps you excluded are no longer saved to disk or kept in memory.
- **Weather:** A malformed weather response no longer makes the app quit.
- **Connection Diagnostics:** The outage history no longer logs the hours MacPocket was closed as an outage.
- **Network Traffic:** The session total no longer drops when an app quits.
- **Wi-Fi:** The page no longer flashes "not connected" when macOS returns an empty signal reading.
- **Wi-Fi:** A failed scan is retried every 30 seconds instead of every 2.
- **Local Network:** Reading a device's web page title stops after a few seconds, so a streaming camera cannot keep it busy.
- **Wi-Fi:** The channel column, figure and chart are labelled “Channel” in English instead of “Source”.
- **System Monitoring:** The memory breakdown shows “Kalıcı bellek” in Turkish instead of the English “Wired”.
- **Tools:** The Base64 and URL tool reads “Decode” instead of “Resume” and the JSON tool “Minify” instead of “Minimize”.
- **Interface:** The Clear buttons in Clipboard, Shelf, Speed Test and other pages read “Clear” instead of “Clean”.
- **Benchmark:** The disk video fit table labels the recording column “Recording” instead of “Storage”.
- **Disk Cleaner:** The System Data action that stores files compressed reads “Shrink” instead of “Minimize”.
- **Developer:** The waiting badge reads “Waiting” instead of “Sleeping”.
- **Local Network:** A device’s vendor reads “Manufacturer” instead of “Developer”.
- **System Monitoring:** The free memory legend reads “Free” instead of “Empty”.
- **Display Brightness:** Time pickers and chart axes read “Time” instead of “Clock”.
- **Power Schedule:** The time picker reads “Time” instead of “Clock”.
- **Port Manager:** The stop dialog’s button reads “Stop” instead of “Quit”.

### Security
- **Local Network:** Scanning an added range that is reached through a VPN or another connection no longer sends its traffic unprotected over the local network.
- **Disk Manager:** An item removed with administrator rights is deleted only from the checked folder, even if its path changes while the password prompt is open.
- **Applications:** An app or leftover removed with administrator rights is deleted only from the checked folder, even if its path changes meanwhile.
- **Hosts File:** The file is written only with the exact text MacPocket prepared, even if the temporary copy is changed while the password prompt is open.
- **Hosts File:** An entry’s address can no longer add extra fields or lines to the file.
- **Weather:** Your location and API keys are no longer saved in the app's disk cache or cookies when weather is fetched.
- **Clipboard:** Images that earlier versions saved from apps you excluded are removed when the history loads.

## 1.4.0 — December 9, 2026

### Features
- **Developer:** A new Developer page: move Xcode and package caches to an external drive, manage simulators, and see your git projects and dev servers.
- **Disk Cleaner:** Knows developer data: idle project build folders, merged worktrees, old simulator runtimes, Docker and Gradle.
- **Disk Cleaner:** An optional safe clean runs on its own when free space drops below a threshold you choose.
- **Port Manager:** Shows each server's project and type, opens it in the browser and gives a QR code to open it from a phone.
- **Forgotten Processes:** Names Xcode helpers, Gradle, Jupyter, Ollama and Docker; virtual machines and kernels are never stopped on their own.
- **Keep Awake:** An optional "Resume after restart" setting turns Keep Awake back on after a quit or restart, with the time left.

### Improved
- **Disk Cleaner:** Each removal shows whether it was removed, skipped or failed and why; Safe rows are checked again right before removal.
- **Disk Cleaner:** The Trash of external APFS drives can be listed; exFAT and FAT drives are marked as unsuited to development.
- **Port Manager:** Stopping a process first checks it is still the same process; stopping Ollama or LM Studio warns that the model unloads.

### Fixed
- **Disk Cleaner:** Simulator data and runtimes show when they were last used again with current Xcode releases.
- **Disk Cleaner:** A cache folder that holds a browser profile, with its sign-ins and saved logins, is no longer listed as safe to clean.
- **Disk Cleaner:** Archiving a folder that holds a named pipe or socket stops with the reason instead of waiting up to an hour.
- **Disk Cleaner:** Shrink also compresses files whose names start with ._ and leaves a file with a resource fork as it is.
- **Disk Cleaner:** Archiving keeps files whose names start with ._, and archive and restore check every entry before anything is removed.
- **Disk Cleaner:** Removing coding session logs keeps Claude Code’s memory notes and warns that the sessions can no longer be resumed.
- **Disk Cleaner:** Go caches are cleaned with “go clean” and read-only folders are no longer left half-deleted; a partial removal says what is left.
- **Disk Cleaner:** Homebrew, MacPorts and version manager installations are explained but no longer offered for removal as unexplained folders.
- **Disk Cleaner:** Editor extensions, Cargo and Go caches warn what a removal costs, and editor extensions stay while VS Code or Cursor is open.
- **Keep Awake:** The end time is always shown in 24-hour form, such as 07:05, whatever the system clock setting.
- **Disk Cleaner:** With Move to Trash chosen, the automatic clean now says the files moved to the Trash and the space is freed when it is emptied.
- **Disk Cleaner:** Archiving saves the archive’s record before the folder is removed, so a nearly full disk can no longer leave an archive unlisted.
- **Disk Cleaner:** An unreadable archive list stops changes instead of being overwritten, and archives on a disconnected disk stay listed.
- **Interface:** After ⌘H, the brightness indicator, Shelf, Command Bar and other floating panels no longer bring the main window back.

## 1.3.5 — December 8, 2026

### Features
- **Mouse:** Buttons can switch to the previous or next tab, toggle the left or right sidebar, or ⌥-click.
- **Mouse:** Tab and sidebar actions run the app's own menu command, so they follow the app's shortcuts.
- **Trackpad:** Turning two fingers can switch to the next or previous tab, one tab per step.
- **Trackpad:** Rotation sensitivity has three steps, and continuous stepping while you keep turning can be turned off.
- **Trackpad:** Pinching in can close a tab and spreading out can reopen the last closed one.
- **Trackpad:** Pinch gestures use two or three fingers.
- **Trackpad:** A four-finger swipe left or right can toggle a sidebar.
- **Trackpad:** Swiping right brings in the left sidebar, as content follows your fingers; the direction can be reversed.
- **Trackpad:** If four-finger swipes already move between Spaces, tap the left or right half with four fingers instead.
- **Trackpad:** Every gesture can do something different in each app.
- **Trackpad:** Apps you choose are left untouched by trackpad gestures.
- **Trackpad:** Each gesture has its own action; Leave unchanged keeps it off.
- **Trackpad:** Gestures added in this version stay off until you turn them on.
- **Trackpad:** The page warns when a system gesture or the Window Switcher uses the same motion.
- **Trackpad:** Pressing down with three fingers can middle-click, ⌥-click or run an action, unless three-finger drag is on.
- **Trackpad:** Optionally stop macOS zoom or Spaces swipes in apps where both pinch or swipe directions have an action; hold ⌘ for macOS’s.
- **Trackpad:** A Try It card shows your fingers live, the last gesture and what it would do in the frontmost app.
- **Trackpad:** Trial mode shows gestures without running them; it turns off when you collapse the card or leave the page.
- **Trackpad:** Each gesture row has a small drawing of the motion; gestures without an action are greyed out.
- **Trackpad:** Pause every gesture for 15 minutes, an hour or until you turn them back on; a pause survives a restart.
- **Trackpad:** A Shortcuts action pauses or resumes trackpad gestures.
- **Trackpad:** An optional light haptic confirms each rotation, pinch or swipe that runs its action.
- **Trackpad:** Pinch and four-finger swipe distances can be short, normal or long.
- **Trackpad:** Recommended Settings assigns a useful set of actions in one click; Reset to Defaults starts over. Both can be undone.
- **Trackpad:** Profiles are listed with each app and how many gestures it changes, and a profile can be copied to another app.
- **Trackpad:** In a profile for an open app, tab and sidebar actions show the menu command or shortcut they will run there.
- **Trackpad:** Trackpad gesture settings can be exported to a file and imported again.
- **Trackpad:** Sidebar actions, on mouse buttons too, now work in Codeyard, Gemini and ChatGPT, and open Claude’s side panel.
- **Trackpad:** Tab actions in the ChatGPT app run its own tab menu commands.
- **Trackpad:** Search the app list and filter it to all apps, apps with a profile or apps left alone.
- **Trackpad:** Each app in the list has a switch; turning it off stops gestures there and keeps its profile for later.
- **Trackpad:** The Tools hub shows whether gestures are active, paused, waiting for Accessibility or have no trackpad.
- **Trackpad:** The menu bar panel shows when gestures are paused or waiting for Accessibility, with a way to fix it.
- **Trackpad:** In a full-screen app, a short tip says to hold ⌘ to switch desktops while swipes are held back; at most 3 times.
- **Trackpad:** New action Reopen closed, or new tab: reopens the last closed tab, or opens a new tab when there is none.
- **Trackpad:** Recommended Settings now has spreading reopen the last closed tab, or open a new tab when nothing is closed.

### Improved
- **Trackpad:** Recognizing gestures takes about a third of the work per touch update, so fingers on the trackpad cost less CPU.
- **Settings:** The export and reset notes now say that mouse and trackpad settings are included.
- **What's New:** Every section, fixes and earlier versions included, is shown in full instead of folded away.

### Fixed
- **Clipboard:** A history file that can't be read is kept as history.unreadable.json instead of being replaced by the next copy.
- **Weather:** Temperatures just below zero show 0°C instead of -0°C.

## 1.3.4 — December 7, 2026

### Improved
- **What's New:** Each change is one line starting with a dash, without the large icons.
- **What's New:** New, improved, changed and removed items each have their own heading.

### Fixed
- **Mouse:** The Mouse Buttons page no longer redraws every second while the tool is on.
- **Mouse:** Mouse buttons keep working after macOS pauses MacPocket while you record a button or a shortcut.
- **Hidden Settings:** The page shows a change made in Finder or Terminal as soon as you come back to MacPocket.
- **Mouse:** Scrolling settings follow Accessibility being granted or revoked without bringing MacPocket to the front.
- **Mouse:** When macOS refuses scroll events, the Scrolling tab says so and offers Try Again.

## 1.3.3 — December 6, 2026

### Features
- **Forgotten Processes:** MacPocket notices work that keeps a core busy for half an hour with nobody watching.
- **Forgotten Processes:** Examples are a simulator booted days ago, a headless browser a test left behind or a dev server whose terminal was closed.
- **Forgotten Processes:** Your apps, macOS itself and anything running in an open terminal or editor are never stopped automatically.
- **Forgotten Processes:** Each process is checked again before it is stopped, and a simulator is shut down properly.
- **Forgotten Processes:** What MacPocket finds appears at the top of System Monitor › Task Manager, on the Overview and in the menu bar panel.
- **Forgotten Processes:** A notification offers Stop, Keep Running, Pause for 1 Hour and Always Ignore.
- **Forgotten Processes:** Settings › Monitoring sets the threshold, the duration and what happens for each kind of process: off, notify or stop automatically.
- **Forgotten Processes:** Settings › Monitoring also holds the always-ignored list and a history of the last 50 stops.

## 1.3.2 — December 6, 2026

### Features
- **Updates:** A new version found in the background no longer opens a window by itself.
- **Updates:** It appears as a small notice at the bottom of the sidebar and above the menu bar panel's footer.
- **Updates:** Once it is downloaded, one click relaunches into the new version.
- **Updates:** The relaunch waits while a benchmark, a Homebrew operation, an uninstall, a file deletion or a screen recording is running, and says which.
- **Updates:** Settings › General › Updates shows whether MacPocket is up to date or why the last check failed.
- **Updates:** If you cancel the relaunch, the update installs the next time you quit MacPocket.
- **Updates:** Quitting during a screen recording now asks first.
- **What's New:** After you relaunch into an update, a What's New window lists what changed since the version you had.
- **What's New:** Each new feature has an Open button that goes to it; fixes and earlier versions are folded away.
- **What's New:** An update installed on quit shows a card on the Overview instead.
- **What's New:** What's New is always in the MacPocket menu and in Settings › About.
- **What's New:** Release Notes now opens the changelog on macpocket.app.

### Improved
- **Updates:** The update window shows the release notes in Turkish when MacPocket runs in Turkish.

### Changed
- **Updates:** New versions download in the background by default and install when MacPocket quits; MacPocket never restarts on its own.
- **Updates:** Settings › General › Updates turns background downloads off, and a choice made there before is kept.

### Security
- **Updates:** MacPocket checks the signature of the update list as well as of the update, and refuses anything changed on the way.

## 1.3.1 — December 6, 2026

### Features
- **Startup Items:** The page also lists login items and helpers that apps carry inside their bundle.
- **Startup Items:** Items you can act on are shown apart from those that macOS and apps manage.
- **Startup Items:** Your own agents can be turned on or off in place, and leftovers whose program was deleted are flagged.
- **Startup Items:** Your own leftovers and broken files can be moved to the Trash after a confirmation.
- **Startup Items:** For leftovers and broken files installed for all users, the Terminal command to remove them is shown to copy.
- **App Freezer:** The page shows how many apps are frozen, with a "Resume All" button.
- **App Freezer:** A rule can freeze its app only while the Mac runs on battery.
- **App Freezer:** Apps playing or recording sound are never frozen.
- **App Freezer:** Apps that can’t be frozen, such as terminals and code editors, are listed with the reason.
- **App Freezer:** Two running copies of an app show where each lives and its version.

### Improved
- **Tools:** Quick Actions has its own tile under System & Maintenance on the Tools page. Before, it could only be opened from the Overview and the Command Bar.

### Changed
- **USB & Thunderbolt:** The Cable Impact Map became the page's "What happens if I unplug it?" panel.
- **USB & Thunderbolt:** Select a USB device or Thunderbolt port to see the disks, open files, network sessions and displays that depend on its cable.
- **USB & Thunderbolt:** Ejecting is handed to Disk Manager, and a Thunderbolt SSD's disk is listed under its cable.
- **USB & Thunderbolt:** Links, favorites and the last-opened page of the old tool open USB & Thunderbolt.

### Fixed
- **Startup Items:** Daemons switched off for the whole Mac and items not allowed to run in the background no longer show as on.
- **Startup Items:** Broken, empty or unreadable files in the startup folders are listed instead of being skipped silently.
- **Startup Items:** Items show the name and icon of the app they belong to where it can be found.
- **Hidden Settings:** Moving the window resize speed slider to its fastest position no longer makes every Apply fail.
- **Settings:** Tool settings saved by an earlier version are no longer reset when an update adds or changes an option.
- **Quick Actions:** "Eject Disks" no longer freezes MacPocket while a busy disk is unmounted.
- **Quick Actions:** "Eject Disks" first lists the disks it will eject, then names each disk that couldn’t be ejected and the app holding it.
- **Quick Actions:** Sleep and Eject confirmations offer "Don’t ask again", and the Desktop Icons tile no longer cuts off its note.
- **Close Protection:** ⌘Q and ⌘W are now guarded in keyboard layouts such as Turkish-F or AZERTY.
- **Close Protection:** Granting or revoking Accessibility takes effect without a relaunch, and the page shows the real state.
- **Maintenance:** "Dock, Finder and Menu Bar" restarts Dock and the menu bar even when Finder is not running.
- **Tools:** Searching the Tools page finds tools by their English names and by Turkish names typed without Turkish letters.
- **Power Schedule:** Adding or cancelling a one-time event no longer discards unsaved changes to the repeating schedule.
- **Power Schedule:** An event switched on without any day can no longer be saved.
- **USB & Thunderbolt:** A Thunderbolt device's link speed is shown again on macOS 27, as the speed the link actually runs at.
- **USB & Thunderbolt:** Plugging in or removing a Thunderbolt-only device such as an SSD updates the page without pressing Refresh.
- **App Freezer:** "Freeze Now" keeps an app frozen until you bring it forward or thaw it.
- **App Freezer:** Safari, Mail and other apps that show web pages now stop completely.
- **App Freezer:** Terminals, code editors and MacPocket itself can no longer be frozen.
- **App Freezer:** If MacPocket quits unexpectedly, the next launch resumes everything it left frozen.
- **App Freezer:** Frozen apps are resumed before logout, restart and shutdown.

### Removed
- **Tools:** System Reports was removed; its information is shown in System Monitor, Power Center and Disk Manager.
- **Tools:** Old links and a remembered last tool open System Monitor.
- **Tools:** Per-interface packet and error counters and the open-files list are no longer shown.

## 1.3.0 — December 6, 2026

### Features
- **Menu Bar Organizer:** Each app's icons go to one of three groups: visible, hidden (shown while expanded) or always hidden.
- **Menu Bar Organizer:** The hidden-icons control is optional and its symbol can be chosen.
- **Menu Bar Organizer:** A global shortcut, "Show All Temporarily" and the menu bar panel's list also reveal icons.
- **Menu Bar Organizer:** Revealed icons hide again after a delay you choose, and the collapsed choice survives a relaunch.
- **Menu Bar Organizer:** Icons can be reordered from MacPocket's list by dragging, move buttons or VoiceOver; MacPocket moves the real menu bar icon and checks the result.
- **Mouse:** One Mouse tool with Buttons, Scrolling and Pointer tabs.
- **Mouse:** Buttons can now open Mission Control, App Exposé, the desktop and Apps, and switch Spaces.
- **Mouse:** Buttons can also close, open and reopen tabs, control media and volume, and send a middle click.
- **Mouse:** Scrolling has separate vertical and horizontal speeds, ⌥ to scroll faster and ⇧ to scroll sideways.
- **Mouse:** Pointer sets the mouse speed and can turn acceleration off; the original settings come back when it is turned off.
- **Trackpad:** A new Trackpad tool assigns actions to three- and four-finger taps (a middle click by default) and warns when macOS uses the same gesture.
- **Dock Previews:** Previews come in small, medium or large, and windows can be ordered by recent use, by name or by opening order.
- **Dock Previews:** Minimized windows can be shown, and 1–9 switches to a window.
- **Dock Previews:** ⌘W and M close and minimize, middle click closes, and a menu offers New Window, Hide All and Quit.
- **Stats Bar:** The Bluetooth module can show a chosen accessory instead of the one with the lowest battery.
- **Stats Bar:** Hidden accessories are left out of the menu bar value and the notifications, but stay listed so they can be shown again.
- **Stats Bar:** A bolt appears next to the value while the shown accessory charges.

### Changed
- **Tools:** Tools are grouped into four categories: Desktop and Productivity, Display and Sound, Input and Devices, and System and Maintenance.
- **Tools:** Mouse Buttons and Mouse Scrolling became the Mouse tool; their links and favorites open its tabs.
- **Stats Bar:** Bluetooth batteries live entirely in Stats Bar › Bluetooth, with every accessory's levels and the low-battery alert.
- **Stats Bar:** The panel's "Bluetooth Batteries…" button became "Settings…", which opens that module.

### Fixed
- **Menu Bar Organizer:** Hidden icons no longer reappear after MacPocket relaunches, and an icon opened from the list hides again afterwards.
- **Dock Previews:** Older settings are kept after an update instead of being reset, and clicking a Dock icon no longer reopens its preview at once.
- **Stats Bar:** Changing the Bluetooth threshold or hiding an accessory no longer sends the same low-battery notification again.
- **Stats Bar:** After Input Monitoring is granted, Logitech battery levels appear within a minute instead of after five.
- **Stats Bar:** AirPods and Logitech accessories coming and going show up sooner, and at once when the list is opened.
- **Stats Bar:** Bluetooth battery levels no longer show a meaningless decimal place, and VoiceOver reads each accessory's levels with charging, low and hidden state.

### Removed
- **Tools:** The Bluetooth Batteries page; its old link opens Stats Bar › Bluetooth.

## 1.2.2 — December 2, 2026

### Features
- **Benchmark:** "How is it calculated?" next to the MacPocket Score explains the score with an example taken from the result on screen.
- **Benchmark:** It shows each test against the reference Mac, the group's geometric mean, the overall score and why disk is scored apart.
- **Benchmark:** Each result says in one line what the test means for everyday use and how it compares with the reference Mac.
- **Benchmark:** A switch shows the change against the compared run instead; raw output and every disk test stay one click away.
- **Benchmark:** Each drive card rates the drive for 4K and 8K ProRes playback and recording, from Apple's published ProRes data rates.
- **SSH Manager:** "Back Up SSH…" copies config, its Include files, keys and known_hosts into one new private folder you choose.
- **SSH Manager:** "Restore from Backup…" brings the backup back on a new Mac and never overwrites anything.
- **SSH Manager:** Restored keys and Include files get owner-only permissions, and missing known_hosts entries are appended.
- **SSH Manager:** After a restore, a report checks each key pair, each host and the permissions, and adds keys to the agent and Keychain.
- **SSH Manager:** A permission check finds SSH files that ssh would refuse and fixes them with one click.
- **SSH Manager:** The permission fix only changes modes, never follows a symbolic link and never deletes anything.
- **SSH Manager:** "Show in Finder" next to the config and known_hosts paths in SSH Settings.

### Changed
- **SSH Manager:** The unsaved-changes status in the toolbar no longer squeezes against the test results, and it opens the save review.
- **SSH Manager:** Save becomes the prominent toolbar button while there is something to save.
- **SSH Manager:** Import also brings the source's known_hosts entries.
- **SSH Manager:** A host whose key differs from the one on this Mac is listed as a conflict and is added only if you choose.
- **SSH Manager:** The per-save backups are called Save History, so they aren't confused with a full SSH backup.
- **SSH Manager:** A `Host *` block shows "Pattern" and what it does instead of an alias.

### Fixed
- **Overview:** The Quick Settings switch is now called "Hidden files and folders"; it shows hidden files and folders such as Library in Finder.
- **SSH Manager:** Importing or adding the first host on a Mac without ~/.ssh/config no longer fails; the file is created readable only by you.
- **Overview:** Clearing the system clipboard asks first when clipboard history is off, because the content can't be brought back.
- **Toolbar:** Refresh, pause and the refresh interval appear only on pages with live monitoring: Overview, System Monitor, Power and Stats Bar.
- **Toolbar:** The Settings button appears in the toolbar only while the sidebar is hidden.

### Removed
- **SSH Manager:** iCloud download handling for the config, known_hosts and import folder.

## 1.2.1 — December 1, 2026

### Features
- **Stats Bar:** "Icons only" shows every menu bar item and the tabs of the panel it opens as just their symbols, in the least room.
- **Stats Bar:** The General page is now a compact settings list with pop-up menus.
- **Stats Bar:** "All items" sets text size, label, symbol, color rule, accent and decimals for every item at once, showing "Mixed" while they differ.
- **Stats Bar:** Panel options choose the tab style, its height, the opening tab and which tabs it shows, without turning off menu bar items.
- **Stats Bar:** Style rows in each module's settings are pop-up menus too.
- **Stats Bar:** The grouped item's fixed-symbol style can use another symbol: pick one from a gallery or type any SF Symbol name.
- **Keep Awake:** The menu bar item can use a cup, eye, moon, lightbulb or bolt, outlined while off and filled while awake.
- **Keep Awake:** A right click on the menu bar item starts or stops keeping awake with the duration you chose last.
- **Keep Awake:** Keep the Mac awake until a time of day, such as "until 18:30" (tomorrow when that time has passed).
- **Keep Awake:** The Power page and the menu bar choose the duration from one pop-up menu with a Start button that remembers the last choice.
- **Keep Awake:** Battery protection ends a session on battery power when the charge falls to 10%, 20% or 30%, and says why.
- **Applications:** The page opens on a summary of apps, updates, apps not opened for 90 days, leftovers and installer files in Downloads and on the Desktop.
- **Applications:** Each part of the summary has a Review button and one main action.
- **Applications:** "Manage Apps" opens a manager with Uninstaller, Updater and Leftovers sections.
- **Applications:** The manager has filters with counts, search, and sorting by name, size or last use.
- **Applications:** A checklist in the manager removes the ticked apps together.
- **Benchmark:** When a benchmark or stress test ends while MacPocket is in the background, a notification gives the score or the stability.
- **Confirmations:** Confirmations for removing apps, installer files and leftovers, clearing the shelf and clearing the outage history have a “Don’t ask again” checkbox.
- **Confirmations:** Settings › General › Confirmations shows the hidden confirmations again.

### Changed
- **Applications:** Uninstalling apps and removing leftovers and installer files always deletes permanently, so the space comes back at once.
- **Applications:** The Trash option is gone from this page.
- **Applications:** Every confirmation names what goes and says it can’t be undone.
- **Applications:** Sizes, last use and signatures are measured in the background and remembered, so the list appears at once and fills in as it goes.

### Fixed
- **Network diagnosis:** A router that ignores ping while traffic gets through reads "Ignores ping" without a green check.
- **Network diagnosis:** The verdict no longer says such a router answered, or blames a weak Wi-Fi signal for it.
- **Network diagnosis:** Without a gateway, the result no longer calls the router working.
- **Network diagnosis:** Each step tells VoiceOver whether it is OK or failing.
- **Wi-Fi:** The link rate shows "—" instead of "0 Mb/s" when macOS reports none.
- **Wi-Fi:** A hidden BSSID says it needs Location access.
- **Wi-Fi:** A placeholder reading (−128 dBm) no longer flashes on the Wi-Fi page, in the menu bar or in the diagnosis; the last real reading stays.
- **Drives:** A link slower than the drive ("Bottleneck: PCIe 3.0 ×4") shows as information, not as a warning, and explains itself on hover in Disk Manager.
- **Drives:** VoiceOver no longer reads badge symbols aloud.
- **Power:** Scheduled power events whose time has passed are no longer listed as upcoming.
- **Sensors:** The DC input power help no longer claims it includes conversion losses; what it measures varies by model.
- **Disk:** Space macOS can free on its own is called "purgeable" and is kept apart from what Disk Cleaner can clean.
- **Health:** The disk trend warning says when the disk could fill ("in about 12 days") instead of "Disk almost full".
- **Health:** The disk trend warning's detail explains how the estimate is made.
- **Local network:** A router found on the network that ignores ping reads "Ignores ping" instead of "No reply".
- **Benchmark:** "Start" says why it is unavailable (no test, or no drive for the disk test) instead of estimating "0 s".
- **Benchmark:** Run notices stay on the Tests tab, and "Stopped" can be closed.
- **Benchmark:** Deleting one result asks first.
- **Benchmark:** The history chart fits its axis to the scores and plots only the current test version.
- **Benchmark:** Score bars no longer fill up at 2,000 on fast Macs.
- **Benchmark:** The compare menu tells runs apart and marks the one in use.
- **Benchmark:** An older result says so, with a way back to the newest.
- **Benchmark:** Unscored test file sizes are marked before a run.
- **Benchmark:** The copied summary names the conditions that may have lowered a result instead of a generic list.
- **Benchmark:** History written by a newer version keeps its extra fields and its order by date.
- **Benchmark:** When the first chosen drive fails, the next drive that measures is the scored one.
- **Benchmark:** Drives whose file system lacks a full flush (some FUSE/NTFS drivers) fall back to fsync instead of failing.
- **Accessibility:** On the Performance page, the test file pop-up has a name, and score bars, stress tiles and disk cells read their values.
- **Accessibility:** Decorative symbols on the Performance page are hidden, and VoiceOver reads the score before the setup.
- **Status colours:** Every screen uses one set of limits, so the same reading is never orange on one page and fine on another.
- **Status colours:** The shared limits are disk 90/95 % full, temperature 80/95 °C, battery 20/10 %, Wi-Fi −70/−80 dBm and swap 2/8 GB.
- **Status colours:** A menu bar item's own limits, once set, still apply to that item.
- **Status colours:** A fully charged Bluetooth device or a fan at top speed is no longer drawn orange or red in the menu bar panels.
- **Memory pressure:** A level macOS doesn't define reads "Unknown" everywhere instead of "Critical" on the memory card.
- **Wi-Fi:** "Fair" and "Weak" start at −70 and −80 dBm, the same points where the signal turns orange and red.
- **Applications:** A symlinked app in an application folder no longer hides the apps in the folder listed right after it.
- **Disk Manager:** Ejecting an APFS drive (most external SSDs) no longer fails with “in use” while Finder can eject it at once.
- **Disk Manager:** A drive whose enclosure stays attached after ejecting is marked “Ejected · safe to unplug” instead of offering Eject again.
- **Search fields:** Search fields show the system focus ring while you type in them.
- **Text fields:** Clicking an empty part of a window ends editing in a text field, so the caret no longer stays in it.
- **Tools:** The text boxes of the practical tools and an AI account's name show the focus ring while you edit them.
- **Shelf and Network:** Clearing the shelf's unpinned items or the internet outage history now asks first and says what is deleted.
- **Shelf and Network:** Removing a shelf item or an internet control rule is marked as destructive.
- **Accessibility:** The "…" menu on screenshot history tiles has a name for VoiceOver.
- **Accessibility:** Esc closes the menu bar's add-link popover.
- **Applications:** The installer files sheet centers its empty and error states, and empty sizes read “0 KB” instead of “Zero kB”.
- **Stats Bar:** The AI Quotas item's warning and critical sliders now change the item's colors; before, moving them did nothing.
- **Stats Bar:** The Bluetooth Batteries item is colored like its panel: red at or below the low-battery threshold, orange up to 15 points above it.
- **Stats Bar:** Changing the low-battery threshold on the Bluetooth page recolors the Bluetooth Batteries item at once.
- **Stats Bar:** The Power panel colors the battery ring with the item's battery thresholds, so the ring and the item agree at every charge.
- **Stats Bar:** The grouped item's warning dot now gives the same verdict as Overview and the Health item.
- **Stats Bar:** The grouped item's warning dot also shows a low battery under the alert threshold set in Settings › Notifications.
- **Network:** Network speeds and transferred data on Overview, the Network Traffic page and the Health hint use the size unit chosen in the Stats Bar.
- **Network:** Disk sizes stay decimal, as in Finder.
- **Displays:** The menu bar's night mode offers the same one-hour pause as the Displays page, in the day too, and a way to end it.
- **Displays:** The "set by hand" note in the menu bar shows only while a schedule runs, as on the page.
- **Clipboard:** In the menu bar, a click says "copy" when pasting on select is off.
- **Clipboard:** Images in the menu bar no longer offer "plain text".
- **Clipboard:** The menu bar adds "Show in Finder" for files and link cleaning, like the Clipboard History page.
- **Stats Bar:** The Launcher and Events items update when a favorite is added or an event is recorded, also while monitoring is paused.
- **Keep Awake:** Switching "Keep the display on too" now changes the running session at once, on the Power page and in the menu bar alike.
- **Keep Awake:** The Power page and the menu bar offer the same durations: 15 min, 30 min, 1, 2, 4 and 8 hours, or until stopped.
- **Keep Awake:** An open menu bar panel follows automation being switched on or off in the window.

## 1.2.0 — November 30, 2026

### Improved
- **System Monitoring:** The Overview has one memory and swap card with a donut of the memory components that always adds up to the physical memory.
- **System Monitoring:** The swap tank fills with the swap in use and turns orange, then red, as it nears full.
- **System Monitoring:** The memory card shows the kernel's memory pressure and the swap total.
- **System Monitoring:** Memory cleaning clears the file cache after a confirmation and one administrator prompt, and reports the cache actually freed.
- **System Monitoring:** Memory cleaning advises from the pressure and, when apps hold the memory, links to the Task Manager sorted by memory.
- **System Monitoring:** The Compute tab charts the processor and the GPU together over the last minute as smooth curves.
- **System Monitoring:** The load of every core shows as a slim column, efficiency cores in green, with the load averages.
- **System Monitoring:** The GPU shows as rings, next to a Metal memory and scene card for graphics developers.
- **Task Manager:** Processes of one app, such as a browser and its helpers, fold into one row with their totals; a switch turns this off.
- **Task Manager:** The list shows the 60 busiest rows by default, with "Show all" for the rest; a search always covers every process.
- **Task Manager:** A Growth column shows how much a process's memory changed since the list was first shown.
- **Task Manager:** A strip above the list shows process and thread counts, CPU and memory use, and the busiest process by CPU and by memory.
- **Task Manager:** Rows are shorter, show app icons and have a bar behind the CPU and memory numbers.
- **Task Manager:** The details panel opens only when a process is selected.
- **Menu bar:** The CPU popover shows efficiency cores in green and performance cores in the usual colour; an Intel Mac shows one colour.
- **Task Manager:** The process list ends with a "System and other processes" row, so the rows add up to the total in the header.
- **Overview:** The Keep Awake tile names the other apps and tools keeping the Mac awake, such as caffeinate, leaving out Apple's own services.
- **Overview:** Tiles say when something failed instead of showing an endless "…" or an old result.
- **Overview:** A banner says when live monitoring is paused or the readings stopped updating.
- **Overview:** The Applications tile says "All up to date" when no update is found.
- **Overview:** Clicking the reading on a tile that only shows a reading, such as CPU or disk, opens its page.
- **Overview:** The arrow next to every tile title is always visible, and the tooltip names the page the tile opens.
- **Overview:** Keep Awake lists an app once even when it runs twice.

### Changed
- **System Monitoring:** The "Live · 2 s" badge and the System card are gone, because the tiles above already show those figures.
- **System Monitoring:** The page now has three tabs: Overview, Compute and Task Manager.
- **System Monitoring:** Task Manager moved here from Tools, and ⇧⌘T still opens it.
- **Settings:** The page opened at launch can be a single System Monitoring tab.
- **Settings:** A fixed launch page always opens its first tab; "Last open page" still restores the tab too.
- **Overview:** The CPU and Memory tiles open the matching System Monitoring tab instead of whichever tab was open last.

### Fixed
- **Task Manager:** Searching by name no longer depends on the system language, and sorting by name ignores case.
- **Task Manager:** A right click builds its menu for the row under the pointer instead of the previously selected one.
- **Disk Cleaner:** With Full Disk Access already on, the note about places that could not be read no longer asks for it again.
- **Disk Cleaner:** The note says macOS protects those places from every app, such as the Spotlight index and some system caches.
- **Disk Cleaner:** Resetting simulator data while a simulator runs stops with a clear message that says what to shut down.
- **Disk Cleaner:** A file that disappears while a scan runs is no longer counted as a place that could not be read.
- **Task Manager:** The footer, the CPU column tooltip and the menu bar's top-CPU list now say how process CPU is measured.
- **Task Manager:** By default 100% is the whole Mac, so one busy core reads about 6% on a 16-core Mac.
- **Overview:** The health badge uses the same report as the menu bar's Health item, so both give the same verdict.
- **Overview:** Clicking the health badge opens System Monitoring.
- **Overview:** The Disk bar turns orange below 10% free and red below 5%.
- **Task Manager:** Process CPU no longer averages over the time the list was closed, and an old list no longer shows when it reopens.
- **Overview:** The Hidden files switch re-reads Finder's setting when MacPocket comes to the front, so it no longer shows a stale state.
- **Overview:** The Hidden files switch says when the setting could not be saved or Finder could not restart, instead of flipping back.
- **Overview:** Tiles say what they mean before data arrives, such as "Measuring…" instead of "0 cores".
- **Overview:** The Cleanup tile shows how old its scan is, and disabled buttons say why.
- **Overview:** VoiceOver reads the bars with their values and the Keep Awake buttons by their duration instead of "∞".

### Security
- **Privileged helper:** A release build's helper refuses every client when its own signature carries no Apple team.
- **Privileged helper:** The helper no longer trusts the app's bundle identifier alone, which any local process can claim.

## 1.1.0 — November 30, 2026

### Features
- **Benchmark:** A new Benchmark page measures the CPU, GPU, memory and disk in standard units people can compare.
- **Benchmark:** CPU tests are EEMBC CoreMark (single and all cores), LZFSE compression and SHA-256.
- **Benchmark:** GPU tests measure FP32/FP16 TFLOPS, GPU bandwidth and SGEMM through Metal.
- **Benchmark:** Memory tests measure STREAM bandwidth and random-access latency.
- **Benchmark:** Disk tests run CrystalDiskMark's SEQ1M/RND4K profiles on the internal SSD and any external drives you select, in one run.
- **Benchmark:** Every result is validated, scored as a MacPocket Score against a reference Mac, saved to history and compared with earlier runs.
- **Benchmark:** Results copy as text or save as JSON.
- **Benchmark:** A run on battery, in Low Power Mode, while hot or under memory pressure is flagged, because those conditions lower the numbers.
- **Benchmark:** The benchmark is also available as `macpocket-probe benchmark`.
- **Benchmark:** Each drive shows how it is attached: Apple internal SSD, Thunderbolt 3/4/5 or USB with link speed, and the enclosure's name.
- **Benchmark:** Each drive shows its negotiated PCIe link against what the drive and its enclosure support, and the theoretical ceiling.
- **Benchmark:** A bottleneck is explained, such as a PCIe 4.0 SSD running at PCIe 3.0 in an older enclosure.
- **Benchmark:** Results show how much of the link a drive reached.
- **Benchmark:** The drive connection details are also available as `macpocket-probe disk-connection`.
- **Benchmark:** A stress test loads the CPU, GPU and memory for 1 to 60 minutes with live rates, temperature, fan and power.
- **Benchmark:** The stress test reports how stable performance stayed and checks the allocated memory for bad reads.
- **Benchmark:** The stress test stops by itself on critical heat, memory pressure or low battery.
- **Benchmark:** The stress test is also available as `macpocket-probe stress`.
- **Disk Manager:** A new page brings every disk task together in three tabs: Overview, Disk Cleaner and Space Map.
- **Disk Manager:** It replaces the Cleanup and Disk Analysis pages and the disk tools.
- **Disk Manager:** Saved launch pages, Shortcuts, menu bar links and command bar entries open the matching tab.
- **Disk Manager:** Overview shows each drive in one card with free space, connection, link bottleneck, SSD health and temperature.
- **Disk Manager:** Overview mounts unmounted volumes, ejects drives safely and lists the apps keeping a drive busy.
- **Disk Manager:** The space breakdown shows system, snapshot and purgeable space separately, and each category opens in the cleaner or the map.
- **Disk Cleaner:** Explains what macOS reports as System Data by measuring caches, logs, simulators, backups, build folders and more one by one.
- **Disk Cleaner:** Each item shows a safety level, what removing it costs and the exact commands it runs.
- **Disk Cleaner:** One button cleans what is safe to remove now.
- **Disk Cleaner:** Rows whose app is open or that need a password are skipped, and the reason is shown.
- **Disk Cleaner:** The last results are kept between launches, so the tab opens instantly without scanning.
- **Disk Cleaner:** Automatic and Shortcuts cleaning only touch known safe items, never ask for a password and never include per-app caches.
- **Space Map:** One scan of a folder or drive feeds a treemap, lists of large, old and duplicate files, and a folder view.
- **Space Map:** One selection is shared across all of these views.
- **Space Map:** Click selects a tile; double click opens a folder or previews a file with Quick Look.
- **Space Map:** Duplicates are compared by content, and one copy is always kept.
- **Space Map:** Files inside developer folders such as `.git` or `node_modules` are never offered as duplicates.

### Improved
- **Disk Manager:** Every tab shares one scan status row, one empty state and one place for the scan button.
- **Disk Manager:** ⌘R rescans, Esc stops, and the layout fits a 960-point window.
- **Disk Manager:** The map, lists and badges work with VoiceOver and the keyboard, and large maps stay smooth while hovering.

### Fixed
- **Disk Manager:** SSD health stays visible after the first reading.

### Removed
- **Tools:** Similar Images and the Files category, now covered by Space Map.

### Security
- **Disk Manager:** Removing from Disk Cleaner or Space Map asks for Touch ID or the password when that setting is on.
- **Disk Manager:** A removal plan is checked again right before it runs, and an item that changed since the scan is left in place.
- **Disk Manager:** A plan that empties the Trash says it is permanent, even in Move to Trash mode.

## 1.0.1 — November 27, 2026

### Features
- **SSH Manager:** Import hosts and keys from another Mac in one step, from a copied `~/.ssh` folder or a config file.
- **SSH Manager:** A review sheet lists new hosts, keys and warnings before anything changes.
- **SSH Manager:** Imported keys get owner-only permissions, and an existing file is never overwritten.
- **SSH Manager:** "Enable for System ssh" lets Terminal, VS Code Remote-SSH and git use a config kept elsewhere, such as iCloud Drive.
- **SSH Manager:** A review sheet shows the exact change to `~/.ssh/config` first, and changed files are backed up.

### Improved
- **SSH Manager:** Lines ssh cannot read, such as a stray character, now show a warning with the line number before saving.
- **SSH Manager:** A config in iCloud Drive that is not downloaded yet is now downloaded instead of offered as a new empty file.
- **SSH Manager:** Banner and toolbar buttons keep their natural width, so labels no longer get squeezed on narrow windows.

### Fixed
- **Language:** The first launch follows the macOS language order instead of always opening in Turkish.
- **Language:** A system language that is neither English nor Turkish falls back to English.
- **Installer:** The disk image window shows its whole artwork again on macOS 27, and icon labels no longer hit the card edges.
- **Installer:** The disk image instructions lead in English, with Turkish below.

### Security
- **SSH Manager:** Hosts warn when a private key can be read by other users and offer a one-click permission fix.
- **SSH Manager:** Hosts warn when a private key sits in a cloud-synced folder.

## 1.0.0 — November 27, 2026

First public release. MacPocket is now open source under the MIT License.

### Features
- **Project:** Source code, contribution guide, security policy and architecture documentation are public.

### Improved
- **Network Speed:** The test no longer ties up worker threads for its whole duration.

### Changed
- **Main window:** The window opens at a size that shows the Overview in four columns without resizing.
- **Weather:** Visual Crossing, MET Norway and Open-Meteo provide forecasts without a key.
- **Weather:** WeatherAPI.com, Pirate Weather, OpenWeather and Tomorrow.io work with your own free API key.
- **Weather:** A saved selection of the removed source falls back to Visual Crossing.

### Fixed
- **Fan control:** If the temperature sensor stays unreadable for five seconds, the fans go back to macOS.
- **Fan control:** A failed fan release is retried every second instead of being forgotten.
- **Port Manager:** A hanging `lsof` now times out after 15 seconds instead of blocking the page.
- **Commands:** Many commands timing out at once no longer delay each other.
- **Commands:** A command that leaves a background process behind now returns its output at once.
- **Cleanup:** When an administrator removal times out or is cancelled, the result lists what was actually removed.

### Removed
- **Weather:** The previous third-party weather connection.

### Security
- **AI Usage:** Codex sign-in files that are named pipes or larger than 256 KiB are refused.
- **AI Usage:** A sign-in command that ignores a termination request is killed after two seconds.
- **Fan helper:** A fault is logged when the helper can identify its client only by name.
- **Cleanup:** Removal with administrator rights always refuses system folders, the home folder and its Library.

## 0.5.1 — November 23, 2026

### Changed
- **Release:** All 0.5.0 changes ship for the first time in this release; see the 0.5.0 notes below.

### Fixed
- **Overview:** Row names were shown twice in Overview › Quick Settings.
- **Command Bar:** Return and Esc from the Accessibility Keyboard, Switch Control or scripts now run the command and close the panel.

## 0.5.0 — November 23, 2026

### Features
- **Liquid Glass:** A new setting at Settings › Appearance › Material draws tabs, search fields, buttons and panels with Liquid Glass.
- **Liquid Glass:** With the setting off, MacPocket's own controls use opaque, flat surfaces.
- **SSH Manager:** The SSH Manager follows the Liquid Glass setting too.
- **Connection Diagnostics:** A new first tab in Network Management measures the modem, the internet and DNS separately.
- **Connection Diagnostics:** The faulty link is flagged with a recommended action, and ping runs only when you press the button.
- **Internet outages:** While MacPocket is open, disconnections of 5 seconds or longer are recorded.
- **Internet outages:** Optional notifications tell you when the connection drops and when it returns.
- **Sidebar search:** Search across all pages, tools and network tabs that ignores Turkish diacritics, available with ⌥⌘F.
- **Last open page:** A "Last open page" option under Settings › General › Page to open at launch. The tool and network tab are remembered as well.
- **Shortcuts and Spotlight:** "Open MacPocket Page" and "Diagnose Connection" actions.
- **Help menu:** MacPocket Help, Changelog, and Report a Problem replace the empty "Help isn't available" item.
- **Network Management:** The network tools now appear in the sidebar as a single page with tabs.
- **Network Management:** Only the selected tab's tool runs.
- **Stats Bar:** In the grouped layout, each module can also get its own menu bar item.
- **Fan control:** When the app updates, the helper restarts itself and manual fan speeds are re-sent.

### Improved
- **Fan control:** The card tells "reading", "unreadable" and "no fan" apart, and requests give up after 10 seconds.
- **Fan control:** "Reinstall Helper" is offered if the helper registration is corrupted.
- **Accessibility:** Icon-only buttons and menus have VoiceOver names.
- **Accessibility:** Rows you select by clicking also have keyboard and VoiceOver actions.
- **Accessibility:** Cleanup checkboxes and Local Network device rows can be focused with the keyboard and selected with Space or Return.
- **Accessibility:** A scan of 54 pages found no unnamed interactive elements left in the app.
- **Connection Diagnostics:** Ping uses the median of three replies, so one delayed reply no longer makes a fast connection look "slow".
- **Menu Bar Editor and SSH:** The plain text fields match the search fields on other pages.
- **Page layout:** Secondary buttons no longer look like primary ones.
- **Page layout:** Switches have one size and sit on the trailing edge of settings rows.
- **Page layout:** Settings forms align under the title, and wide cards span the full page width.
- **Overview:** Tiles use a module-colored highlight instead of a growing hover effect. Quick Actions and Screenshot use the same style.
- **SSH Manager:** The SSH Manager uses the same icon box as other pages.

### Changed
- **Page layout:** Every page now follows the same order: title, summary, full-width section tabs, then content.
- **Appearance:** New installs start with monochrome icons.
- **Apps:** App Leftovers is now the third tab of the Apps page (also reachable from search and the Command Bar).
- **Apps:** Apps that ship with macOS and cannot be deleted are no longer listed.
- **Apps:** Apple apps installed from the App Store or downloaded separately, such as Xcode, can now be uninstalled.
- **Liquid Glass:** The sidebar, toolbar, and menus are always drawn with glass by macOS.
- **Tools:** Practical Tools were removed from the sidebar and open within Tools, with a new icon.
- **Translations:** 391 unused English translations left over from removed features were deleted.

### Fixed
- **Fan control:** The app crashed when the helper service was unreachable.
- **MAC scan:** The app crashed when the helper was unreachable during a MAC scan.
- **Port Manager:** Process numbers for multi-port processes rendered as a vertical stack of characters.
- **Display Brightness:** Cards overflowed the page in a narrow window.
- **Interface:** "Save" buttons appeared as "Record" in English.
- **Interface:** Interface APIs deprecated in macOS 27 were updated.
- **Apps:** When macOS denies an app's removal, it can now be deleted permanently with an administrator password.
- **Apps:** Uninstall waits 15 seconds for heavy apps to quit.
- **Disk X-Ray:** Revisiting the page no longer starts a new full-disk scan, which froze the app after a few visits.
- **Disk X-Ray:** Results are kept between visits, and the last scan time is shown.

### Removed
- **Tools:** Update Center and Workspaces were removed, along with their saved layouts and repository links.
- **Tools:** Screen Time, Macros, Text Shortcuts, Focus Session, macOS Tools, Support Report and Privacy Check were removed.
- **Tools:** The Focus module left the menu bar; saved data from removed tools is left untouched.
- **Sidebar:** The logo and tagline were removed from the sidebar.
- **Power Center:** The Energy Settings and Power Reports buttons left the header; they remain in the Settings tab and System Reports.
- **Stats Bar:** The 1×/1.5×/2× selector in the preview was removed.

## 0.4.0 — November 19, 2026

### Features
- **Menu bar icons:** A new "Icon and value" style.
- **Menu bar popover:** The Summary tab (health score, CPU/memory/disk/network tiles, recent events) is the default first tab.
- **Menu bar popover:** The Clipboard tab, shown when clipboard history is on, supports search, a type filter, click to paste into the frontmost app, and pinning.
- **Menu bar popover:** The Health tab answers "Why is my Mac slow?" with load, memory, swap, heat and disk, each with a one-click fix.
- **Menu bar popover:** The Events tab lists sleep/wake, network drops, heating, memory pressure, and disk mount/eject.
- **Menu bar popover:** The Launcher tab holds favorite apps, folders, files, and links.
- **Menu bar popover:** The Disk tab estimates when the disk will fill based on the last week's trend.
- **Menu bar popover:** Process lists offer Quit, Force Quit, and Show in Finder from the right-click menu.

### Improved
- **Menu bar icons:** Drawings snap to the display's pixel grid, so they stay sharp on non-Retina displays too.
- **Menu bar icons:** Values use the menu bar clock's typeface, and small text is at least 10 pt.
- **Menu bar icons:** Warning and accent colors tint only the value and graph; the icon and label keep the menu bar's color.
- **Menu bar icons:** The attention dot no longer changes the item's width, and grouped icons were redrawn.
- **Menu bar popover:** Content switches instantly, and the selected tab is highlighted in the accent color.
- **Menu bar popover:** The tab bar scrolls when it does not fit.
- **Menu bar popover:** It uses a clean background and cards like macOS Settings, in light and dark appearance.
- **Menu bar popover:** Text uses only macOS type styles, at least 10 pt.
- **Performance:** The main window's last page is no longer drawn in the background while the window is closed.
- **Performance:** Process paths, running apps and temperature sensors are read far less often.
- **Performance:** The menu bar uses 0.5% CPU instead of 2.0% with the window closed, and 1.4% instead of 3.1% with the popover open.

### Changed
- **Menu bar popover:** The popover is a fixed-size window that does not jump when tabs change.
- **Menu bar popover:** New installs start with Summary, CPU, Memory, Network, and (if clipboard history is on) Clipboard. Existing selections are preserved.

### Fixed
- **Cleanup:** The page's ring animation kept running when the page was empty and used 25% CPU (now 0.5%).
- **Clipboard:** Click-to-paste did not reach the target app.
- **Clipboard:** Saved history was deleted when the clock was set back by a few seconds.

### Removed
- **Menu bar popover:** The "Advanced" switch was removed. Every tab shows full detail.

## 0.3.0 — November 14, 2026

### Features
- **Disk X-Ray:** A new tool breaks "System Data" down item by item.
- **Disk X-Ray:** It measures Xcode, simulators, package managers, toolchains, AI models, logs, Docker, virtual machines, iOS backups and app caches.
- **Disk X-Ray:** It also finds project build folders and unexplained large folders, along with the app that owns them.
- **Disk X-Ray:** Each item is classified as Safe, Review, or Manual.
- **Disk X-Ray:** The exact operations are shown before deleting and can be copied.
- **Disk X-Ray:** "Free X GB" makes the least worrying selection for the amount.
- **Disk X-Ray:** History, trends, growth alerts and items that came back after deletion are kept on this Mac.
- **Disk X-Ray:** "Shrink instead of delete" uses transparent APFS compression; verified archiving and restore are also included.
- **Disk X-Ray:** Small and medium widgets, a menu bar item, and Shortcuts actions to get the size or clean safe items.
- **Disk X-Ray:** Optional external-disk projects, closing simulators on quit, and opening the page from a notification.
- **Disk X-Ray:** Optional daily scan, low-space alert, weekly summary, and weekly safe automatic cleanup.
- **Disk X-Ray:** The command line gains `macpocket-probe system-data [--json | free <GB> | clean [--apply]]`.
- **Keep Awake:** A new setting turns the display off when idle while the Mac stays awake (1–30 min).
- **Keep Awake:** Conditional keep-awake adds "7 days (longest)" to the duration list.
- **Apps:** A single "Remove Completely" button permanently deletes the app and all its files, including user data, after one confirmation.
- **Apps:** The plan is scanned again after the app quits, so files written while quitting are deleted too.
- **Apps:** One administrator password covers system files and root-owned items.
- **Apps:** The uninstall plan also finds Group Containers, Application Scripts, cookies, ByHost preferences, and LaunchAgents.
- **Apps:** It also finds helpers and services under /Library and Application Support folders that match the app name.

### Improved
- **Disk X-Ray:** "Shrink" now works file by file, keeps hard links within the folder, and verifies every copy.
- **Disk X-Ray:** Shrinking needs free space only as large as the biggest file.
- **Disk X-Ray:** Shrinking refuses while a build tool such as cargo or xcodebuild is running in the folder.
- **Disk X-Ray:** The savings are estimated beforehand from a real sample; a 188 GB Rust `target` folder shrank to 63.8 GB.

### Changed
- **Deletion:** Cleanup, Space Lens, File Tools, App Leftovers, and Uninstall now delete permanently by default, freeing space at once.
- **Deletion:** A "Deletion mode" menu on each screen lets you move items to the Trash instead.
- **Deletion:** Emptying the Trash still asks for its own confirmation.

### Security
- **Full Disk Access:** Cleanup, Disk Analysis, Uninstall, and Leftovers show a warning card when the permission is missing.
- **Full Disk Access:** The card opens System Settings with a drag-and-drop card and suggests a restart once the permission is granted.
- **Full Disk Access:** The setup wizard explains these uses.

## 0.2.0 — November 11, 2026

### Features
- **Stats Bar:** A new page with a live preview of the menu bar in light and dark, zoomable from 1× to 2×.
- **Stats Bar:** Modules are sorted by dragging, and each module has its own options.
- **Stats Bar:** Options include a style gallery with real drawings, chart type and width, font size, and label position and alignment.
- **Stats Bar:** A fixed accent color and an independently ordered threshold editor are also available.
- **Stats Bar:** New styles: horizontal bar and ring, and three bars and a live chart for the grouped icon.
- **Clock:** A new module with world clocks (city list in the popover).
- **Menu bar values:** CPU load average, swap usage, and power consumption (W).
- **Appearance:** Seventeen color themes, from MacPocket and Midnight to Nord, Dracula and Graphite, in Settings › Appearance.
- **Appearance:** Each theme's contrast is verified by a test.

### Improved
- **Stats Bar:** The popover is now opaque, takes theme colors, and follows the system's light/dark appearance.
- **Stats Bar:** Stacked label/value and two-line values are vertically centered and aligned to the same edge.
- **SSH Manager:** The icon was redrawn.

### Changed
- **Stats Bar:** Menu bar settings moved from Settings to the main window.

### Fixed
- **Weather:** The location name was written twice ("Ankara Ankara, Türkiye").
- **Stats Bar:** The warning threshold could exceed the critical threshold.
- **Stats Bar:** The grouped popover also showed disabled modules as tabs.
- **Settings:** Popup menu pickers were unreadable in the accent color.
- **Navigation:** The ⌘ shortcut cycle crashed when more than 9 pages were added.
- **Stats Bar:** A menu bar list row toggled the module on and off instead of selecting it under VoiceOver/accessibility.

## 0.1.7 — November 11, 2026

### Features
- **Keep Awake:** A new menu bar module shows a full cup and the remaining time while it is on.
- **Keep Awake:** Its panel holds preset durations, keeping the display on, and automation status.
- **Focus:** A new menu bar module shows the remaining time and progress.
- **Focus:** Its panel holds duration selection, start and end, today's time, and the streak.
- **Bluetooth batteries:** A new menu bar module that shows the accessory whose battery will run out first, colored by threshold.
- **Brightness and night mode:** A new menu bar module shows main display brightness.
- **Brightness and night mode:** Its panel has a slider for each external display, night mode status, sunrise and sunset, and pausing.
- **Brightness and night mode:** All four new modules are enabled in Settings › Menu Bar and appear as their own item in every layout.
- **Weather:** Clicking an hour card opens a separate details page.
- **Weather:** It shows precipitation, feels-like temperature, humidity, wind, pressure, cloud cover, visibility, UV, and dew point when the source has them.
- **Weather:** Missing fields are left empty instead of being filled with zeros.
- **Weather:** The panel shows a large temperature, a humidity, wind and pressure row, a scrollable hourly forecast, and daily temperature bars.
- **Weather:** Location and source settings moved to their own view.
- **Weather:** An empty location, loading, errors, a missing key, and a missing detailed forecast each have their own state.
- **Weather:** Sources can be picked from 11 free options, and the menu bar queries only the selected one.
- **Weather:** Visual Crossing, MET Norway, and Open-Meteo need no key; ECMWF IFS/AIFS Single, GFS, and ICON are separate model options.
- **Weather:** WeatherAPI.com, Pirate Weather, OpenWeather's free endpoints, and Tomorrow.io work with a personal API key.
- **Weather:** Quota and access errors are shown, and each provider has a coverage link.
- **Weather:** Existing users keep their iStat connection until they first change the selection.
- **Uninstall:** The plan shows the app, caches and logs, and user data in separate groups.
- **Uninstall:** Whole groups can be selected, items can be shown in Finder, and a selection summary stays visible.
- **Uninstall:** User data is not selected by default.

### Improved
- **Alt+Tab panel:** With 24 windows, the panel closes in 5–7 ms instead of 383–443 ms.
- **Alt+Tab panel:** The selection animation slides a single frame, and card contents change without animation.
- **UI updates:** The Power, Cleanup, Apps, Local Network, Weather, Screen Time, and Audio Mixer screens refresh only when a value they show changes.
- **AI quota view:** Session and weekly percentages are larger and side by side, with model-specific limits at full width.
- **AI quota view:** The repeated account percentage was removed.
- **AI quota view:** Low and full quota warnings and explicit reset times were added.
- **AI quota view:** The menu panel shows more accounts at once, with stronger text and bar contrast in the light theme.
- **Clipboard history:** Saving to disk moved to a background queue, and changes made during a save are not lost.
- **Clipboard history:** The last save is kept on quit, and a failed save can be retried.
- **Clipboard history:** The on-disk storage preference applies even when clipboard capture is off.
- **Clipboard history:** History that has not loaded yet is never saved over with an empty list.
- **Clipboard history:** Turning on-disk storage back on saves the history and images held in memory.
- **Clipboard history:** Deleting everything does not recreate an empty archive.
- **Clipboard search:** The tool page and quick panel search a shared index prepared in the background as history changes.
- **Clipboard search:** Typing waits 120 ms before searching, and Enter does not paste a stale result while a search is pending.
- **Clipboard search:** Turkish letter matching, source app, type filter, and pinned-first ordering are preserved.
- **Clipboard search:** An empty search shows the list without waiting.
- **Screen Time:** Cards and charts share one day and hour summary instead of adding up the same app durations again.
- **Clipboard list:** Titles for long text come from the first non-empty line without splitting the whole text, keeping the 200-character preview.
- **App Leftovers:** Matching uses the full name and app identifiers instead of walking all installed apps for each candidate.
- **App Leftovers:** The same-vendor warning is kept, and different apps sharing a prefix are not hidden.
- **USB Eject:** The page refreshes from disk change notifications instead of running `diskutil` every three seconds.
- **USB Eject:** If notifications are unavailable, the previous scan serves as a fallback, and a re-attached disk loses its old selection.
- **Fan panel:** Temperature is read only for temperature-dependent profiles, off the UI thread.
- **Fan panel:** Returning to the automatic profile releases the fans to the system and stops the loop.
- **GPU measurement:** Each reading fetches only performance statistics, model, and core count instead of the whole driver table.
- **Menu bar history:** Each measurement now publishes one update instead of two.
- **Weather:** The retry button waits with a single timer instead of a per-second check.
- **Process scanning:** Automatic process reads stop while Task Manager is hidden, minimized, or fully covered.
- **Process scanning:** The list refreshes as soon as the window returns, and pages that do not use process data no longer scan.
- **Process scanning:** The open menu bar process panel and requested report or port reads keep working.
- **Live charts:** Small charts are drawn on a single Canvas instead of one chart element per sample.
- **Live charts:** Smooth curves, colored fill, the negative Wi-Fi scale, and the automatic upper bound are kept; invalid values are skipped.
- **Menu bar panel:** Clicking another MacPocket icon switches the open panel's content instead of closing and reopening it.
- **Menu bar panel:** Native open, close, and resize animations remain, and the Reduce Motion preference is respected.
- **Weather:** The hourly forecast has working previous and next buttons instead of decorative arrows.
- **Weather:** Clicking an hour card shows its date, time, and Celsius temperature, and the details can be dismissed.
- **Weather:** The buttons are disabled at the scroll limits, and the Reduce Motion preference is respected.
- **Uninstall:** After the uninstall confirmation, the app is asked to quit normally first.
- **Uninstall:** No files are moved until the app and the helper processes inside it have quit.
- **Uninstall:** Processes that do not quit need a separate force-quit confirmation, and the plan stays open on error.

### Changed
- **Menu bar settings:** Keep Awake buttons from the Power and Fan panel and night mode items from the right-click menu moved to the new modules.
- **Distribution:** Because the repository is private, downloading requires GitHub access.
- **Distribution:** The anonymous Sparkle update URL is not reachable, so this release must be downloaded from the Release page and installed manually.

### Fixed
- **Menu bar panel:** The open request was lost when clicking between the weather, AI, and other icons.
- **Menu bar panel:** On rapid switching the last target opens, and clicking the same icon again closes the panel.

### Removed
- **Bluetooth batteries:** The separate menu bar icon was removed. If it was previously on, the new module is enabled once automatically.

### Security
- **Weather:** API keys are stored in the Keychain.

## 0.1.6 — November 7, 2026

### Features
- **Alt+Tab window switching:** Animated preview cards, selection with Tab/Shift+Tab while Alt is held, and bringing the window to the front when Alt is released.
- **Alt+Tab window switching:** Nine shortcuts get their own filter, view, and release settings, and window actions can be customized.
- **Cable Impact Map:** For the selected USB/Thunderbolt device, it shows connected disks, open files, matching TCP/SSH sessions, and display and audio effects.
- **Cable Impact Map:** Hardware evidence and user matches are kept separate, and the tool is read-only.
- **Menu Bar Editor:** Apps can be collected into a hidden group and hidden or shown with an arrow button.
- **Menu Bar Editor:** It includes a searchable list and can open an icon.
- **Menu Bar Editor:** The compatibility limit with system panels on macOS 27 is explained in the tool.
- **Update center:** A separate update center covers Sparkle apps outside Homebrew, optional App Store, and public GitHub release sources.
- **Update center:** Checks are started manually, and installation continues in the publisher's flow.
- **Internet Control (experimental):** Allow and block rules by signed app identity, a connection list, and a Network Extension.
- **Internet Control (experimental):** The filter is off at launch, and using it requires macOS extension and network filter approval.
- **Internet Control (experimental):** Rules apply to new connections, and actual blocking is not yet fully verified.

### Changed
- **Distribution:** Because the repository is private, downloading requires GitHub access.
- **Distribution:** The anonymous Sparkle update URL is not reachable, so this release must be downloaded from the Release page and installed manually.

## 0.1.5 — November 6, 2026

### Features
- **DMG installer:** The installer window has MacPocket's own icon, drag-to-Applications install, a Retina background, and Turkish/English instructions.
- **DMG installer:** Automatic updates keep using the existing ZIP and Sparkle flow.
- **SSH Manager:** One workspace to edit SSH config, test connections and ProxyJump, and connect with Terminal, iTerm2, or Ghostty.
- **SSH Manager:** It also manages keys, known_hosts, and backups, with quick connect from a global shortcut.
- **SSH Manager:** The interface is in Turkish and English, and preferences and backups can be imported from existing SSH managers.
- **AI usage tracking:** Claude, Codex/ChatGPT, and Grok quotas can be watched from the menu bar, the usage screen, and a small floating panel.
- **AI usage tracking:** Claude gets separate profiles, profile folder discovery, sign-in through an explicit action, and account management.
- **AI usage tracking:** Quota alerts and a per-account refresh cooldown were added.
- **Command Bar, File Shelf, and Dock Previews:** Quick access to tools and content, collecting and transferring files/text/images, and window previews from the Dock.
- **Screenshot and mouse tools:** Scrolling screenshots, captures pinned to the screen, and per-app mouse button assignments.

### Improved
- **Modules:** Enabling and disabling modules individually and releasing the resources of disabled modules were improved.
- **Audio and updates:** Per-app audio routing, channel-based update sources, and conditional keep-awake were improved.
- **Tools:** Card alignment in tabs was tidied.
- **Alt+Tab:** The panel opens without taking app focus.
- **Alt+Tab:** Quick selection, delayed panel display, and switching to the selected window on Alt release were improved.

### Removed
- **Tools:** Duplicate tool cards for functions available in the sidebar or system settings were removed.

### Security
- **DMG installer:** The DMG download is signed and notarized by Apple.
- **Permissions:** Showing which features use each permission was improved.

## 0.1.4 — November 5, 2026

### Features
- **Case Converter:** 14 text and code formats with Turkish/English İ/ı rules and a live preview.
- **Case Converter:** Line-by-line batch conversion, acronym and number splitting, and Latin letter simplification.
- **Case Converter:** All formats can be compared and copied one by one or together, and a result can become the new input.
- **Case Converter:** Text statistics are shown, processing stays local, and input is limited to 64 KiB.
- **Practical Tools:** A separate offline workspace in the left menu for JSON, Base64, URL encoding, JWT, SHA-256/SHA-512, and UUIDs.
- **Practical Tools:** It also generates passwords and tokens, converts Unix time, compares lines, and makes text or Wi-Fi QR codes.
- **Practical Tools:** Includes search, persistent favorites, examples, temporary drafts, copying, and text/PNG export.
- **Practical Tools:** JSON preserves large numbers and key order, and JWT signatures are not verified.
- **Weather:** The menu bar shows temperature and a condition icon, with an optional feels-like temperature.
- **Weather:** Panels show the hourly and five-day forecasts.
- **Weather:** A city or district can be searched to set the location, and the choice is kept when the app is reopened.
- **Weather:** The location can be changed from the panel or from Menu Bar settings.
- **Weather:** Data refreshes every hour, and the last successful data is kept on connection errors.
- **USB Eject Manager:** Lists external physical disks and their partitions, with safe single or bulk eject.
- **USB Eject Manager:** Shows the processes and open files using a disk, and can switch to Finder or to the app.
- **USB Eject Manager:** Internal and startup disks are protected, and a re-attached disk does not inherit the old selection.
- **Local Network:** Lists devices by name, vendor, type, IP/MAC, and latency.
- **Local Network:** Several networks can be scanned together, including Wi-Fi, Ethernet, and manually added VLAN ranges.
- **Local Network:** The detail panel offers a network map, live ping, port scan, risk warnings, Wake-on-LAN, and new device notification.
- **Local Network:** A normal scan finds MAC addresses on all selected subnets through the helper, with no extra button or password.
- **Local Network:** Direct lookup also adds devices that a normal scan does not see.
- **Power Scheduling:** Recurring wake/power-on and sleep/shutdown times, and one-time events.

### Improved
- **Tool interfaces:** In a narrow window, header actions move to the next line, and short settings screens are scrollable.
- **Tool interfaces:** USB/Thunderbolt, disk health, Bluetooth, network traffic, and startup items show separate loading, empty, and error states.
- **Tool interfaces:** Screen recording shows preparing and saving stages and reports success when the file is complete.
- **Tool performance:** Network Traffic reset no longer launches an extra `nettop`, and stale results do not leak into the new session.
- **Tool performance:** With no external disk, the USB eject list makes one `diskutil` query instead of three.
- **Tool performance:** Weather waits for the hourly refresh instead of checking every minute, and no timer runs without a location.
- **Local Network:** MAC addresses on other subnets are matched over SNMP, with an explanation for interface MACs that cannot be matched.

### Fixed
- **Tool interfaces:** Search focus and keyboard access to the network map were fixed.
- **Tool interfaces:** Audio output errors are now visible.
- **Local Network:** MAC lookup no longer writes results for a network that was removed.
- **Local Network:** Devices found only through Bonjour are listed too.
- **Local Network:** A normal scan no longer triggers reinstallation or approval of the helper.

## 0.1.3 — November 4, 2026

### Features
- **Updates:** Automatic updates via Sparkle, with a "Check for Updates…" menu and automatic checking and downloading in Settings.
- **Screen Time:** Per-app daily and hourly time and 7- and 30-day charts. Idle, locked, and sleep time are not counted.
- **Setup wizard:** A welcome on first launch, live permission status, and a drag-and-drop card for System Settings.
- **GPU:** A module showing GPU usage, processor, and memory in the menu bar, with a detail panel.
- **Network:** Ping, Wi-Fi signal, VPN lock, and an offline warning for the Network module.
- **Menu bar views:** CPU core bars, pie, and disk read/write, with sensor selection for temperature.

### Improved
- **Menu bar editor:** Drag-and-drop ordering in the live preview, add/disable from the shelf, and click to configure.
- **Threshold colors:** The value turns orange at the warning threshold and red at critical (%, °C, ms, dBm).
- **Maintenance:** Revamped with 8 tasks, administrator tasks with a single password, and live status and last-run information.

### Fixed
- **Build:** All compiler warnings in the release build were cleared.
- **Setup wizard:** When macOS restarts the app after a permission is granted, the setup wizard resumes where it left off.

### Security
- **Updates:** Updates are signed.

## 0.1.2 — November 3, 2026

### Features
- **Wi-Fi Analysis:** Signal, noise, BSSID, channel congestion of nearby networks, and a channel recommendation for the modem.
- **Network Traffic:** Shows live which app downloads and uploads how much.
- **Disk Health:** SSD wear, data written, and temperature (NVMe SMART).
- **USB and Thunderbolt:** Connected devices, link speed, and power, with a slow-cable warning.
- **Hosts File:** Redirect or block domains and toggle groups with one click.
- **Screenshot:** Region, window, and full-screen capture, preview cards, history, and annotation.
- **Display Settings:** Hidden HiDPI modes, refresh rate, main display, and mirroring.
- **Bluetooth Batteries:** Device batteries including Logitech, and a low-battery notification.
- **Fan control:** Fan control and a fan card in Power Center.
- **Menu bar:** Hottest sensor and Bluetooth battery indicators.
- **Settings:** A performance group in hidden Settings with animations, App Nap, and Dock settings.
- **Displays:** Volume and mute keys for monitor speakers (DDC).
- **Cleanup:** Profiles and category selection in the scan.
- **Energy:** A new Energy page.

### Improved
- **Cleanup:** A new scan animation.

### Changed
- **Platform:** macOS 27 became the baseline.

### Fixed
- **Bluetooth:** Devices connected with a charging cable stay in the list.
