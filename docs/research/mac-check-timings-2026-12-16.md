# Where the GitHub Mac checks spend their time

The first green run finished in 1,168 seconds, with first screens finishing last. The next run finished in 1,292 seconds when Settings timed out. The check step and the compiler-cache steps had the longest wall times. The third-round logs show that those cache steps ran while the newly booted iPhone was competing for CPU. [First green run](https://github.com/benpham3206/app-workshop/actions/runs/49755130150), [newer run](https://github.com/benpham3206/app-workshop/actions/runs/49759639815).

## First green run

The columns show the five Macs in order of when they finished, last first. All numbers are seconds. Each column adds to its elapsed time from workflow creation. The workflow ended one second after the last job.

| Work | First screens | Planted faults | iPhone | Settings | Performance |
| --- | ---: | ---: | ---: | ---: | ---: |
| Run the checks | 802 | 786 | 790 | 509 | 443 |
| Download and unpack the compiler cache | 287 | 266 | 265 | 293 | 254 |
| Finish the job | 24 | 30 | 21 | 164 | 34 |
| Pack and upload the compiler cache | 8 | 15 | 17 | 20 | 113 |
| Prepare and start the simulator | 18 | 23 | 22 | 15 | 21 |
| Wait for a Mac | 14 | 15 | 14 | 9 | 6 |
| Check out the repository | 3 | 2 | 3 | 3 | 3 |
| Download the simulator cache | 2 | 3 | 1 | 2 | 2 |
| Upload the simulator cache | 0 | 1 | 0 | 0 | 1 |
| Download the prior passes | 2 | 2 | 1 | 1 | 3 |
| Upload the new passes | 1 | 2 | 1 | 4 | 8 |
| Clean up checkout | 2 | 2 | 2 | 7 | 6 |
| Set up the job and fetch the version tags | 2 | 2 | 2 | 2 | 3 |
| Time between steps and rounding | 2 | 4 | 3 | 9 | 3 |
| Total elapsed | 1,167 | 1,153 | 1,142 | 1,038 | 900 |

The Ubuntu verify and specs jobs finished at 26 and 114 seconds. [First screens](https://github.com/benpham3206/app-workshop/actions/runs/49755130150/job/153275948243), [planted faults](https://github.com/benpham3206/app-workshop/actions/runs/49755130150/job/153275948390), [iPhone](https://github.com/benpham3206/app-workshop/actions/runs/49755130150/job/153275948263), [Settings](https://github.com/benpham3206/app-workshop/actions/runs/49755130150/job/153275948284), [performance](https://github.com/benpham3206/app-workshop/actions/runs/49755130150/job/153275948648).

| Job | Main check | Build | Wait for boot and uninstall | The rest of the main check | Checks on the same Mac |
| --- | ---: | ---: | ---: | --- | --- |
| First screens | 785 | 158 | 153 | Audit 470. Other 4. | SDK rules 7. |
| Planted faults | 774 | 189 | 22 | Audit 563. |  |
| iPhone | 736 | 137 | 5 | Unit tests 360. Design board 117. State pictures 111. Other 6. | Factory 241, then Mac mascot 528. |
| Settings | 461 | 85 | 13 | Audit 361. Other 2. | Mac tests 158, then edited Mac scene 330. |
| Performance | 371 | 112 | 19 | Performance tests 238. Other 2. |  |

The build column measures the entire build step. The test commands also include startup. The checks on the same Mac overlap the main check. Subtracting the longest reported lane from its job's check step leaves 17 seconds for first screens, 12 for planted faults, 21 for iPhone, 21 for Settings, and 72 for performance. That remainder includes app generation, input hashing, scheduling, and exit.

The successful audit output kept only totals and the Vision engine's name. It had no per-screen timings, XCTest startup times, or totals for XCTest's idle waits. An earlier first-screen log recorded 243.660 seconds for the XCTest session, including 199.618 seconds for the selected suites. The screen walk took 144.326 seconds and the 38 measurement tests took 55.231 seconds. Startup and finish together took 44.042 seconds. UI activity appeared at 130.14 seconds inside the screen walk, but that timestamp gives no duration for the idle wait itself. [Earlier first-screen job](https://github.com/benpham3206/app-workshop/actions/runs/49732510357).

## Newer run

| Work | First screens | Planted faults | iPhone | Settings | Performance |
| --- | ---: | ---: | ---: | ---: | ---: |
| Run the checks | 933 | 841 | 810 | 975 | 562 |
| Download and unpack the compiler cache | 171 | 305 | 289 | 170 | 279 |
| Finish the job | 31 | 36 | 32 | 26 | 30 |
| Pack and upload the compiler cache | 8 | 13 | 26 | 75 | 8 |
| Prepare and start the simulator | 26 | 24 | 20 | 21 | 24 |
| Wait for a Mac | 6 | 29 | 5 | 4 | 5 |
| Check out the repository | 4 | 3 | 3 | 4 | 4 |
| Download the simulator cache | 2 | 4 | 4 | 1 | 2 |
| Upload the simulator cache | 1 | 1 | 0 | 1 | 0 |
| Download the prior passes | 1 | 6 | 2 | 5 | 1 |
| Upload the new passes | 1 | 1 | 2 | 2 | 1 |
| Clean up checkout | 1 | 2 | 2 | 2 | 2 |
| Set up the job, name the image and fetch the version tags | 2 | 2 | 2 | 2 | 2 |
| Time between steps and rounding | 4 | 5 | 4 | 3 | 1 |
| Total elapsed | 1,191 | 1,272 | 1,201 | 1,291 | 921 |

The Ubuntu verify and specs jobs finished at 30 and 146 seconds. [First screens](https://github.com/benpham3206/app-workshop/actions/runs/49759639815/job/153291072202), [planted faults](https://github.com/benpham3206/app-workshop/actions/runs/49759639815/job/153291071965), [iPhone](https://github.com/benpham3206/app-workshop/actions/runs/49759639815/job/153291072395), [Settings](https://github.com/benpham3206/app-workshop/actions/runs/49759639815/job/153291072220), [performance](https://github.com/benpham3206/app-workshop/actions/runs/49759639815/job/153291072069).

| Job | Main check | Build | Wait for boot and uninstall | The rest of the main check | Checks on the same Mac |
| --- | ---: | ---: | ---: | --- | --- |
| First screens | 895 | 323 | 13 | Audit 550. Other 9. | SDK rules reused a prior pass. |
| Planted faults | 815 | 153 | 217 | Audit 443. Other 2. |  |
| iPhone | 775 | 206 | 6 | Unit tests 104. Design board 304. State pictures 148. Other 7. | Factory 212, then Mac mascot 489. |
| Settings | Timed out |  |  | No audit or edited-scene completion in the log. | Mac tests 449, of which the test command took 448. |
| Performance | 546 | 279 | 22 | Performance tests 243. Other 2. |  |

The check step took another 38 seconds on first screens, 26 on planted faults, 35 on iPhone, and 16 on performance. Settings hit the existing 16-minute check-step limit and spent the rest in cancellation. It announced the audit and both native checks about 13 minutes 51 seconds before cancellation. The native all-module check passed after 449 seconds. The edited-scene check and the audit had no reported result by cancellation. The newer logs also give no per-screen, startup, or idle-wait totals.

## Expected savings and what to measure

| Commit | Change | Expected savings in seconds |
| --- | --- | --- |
| `2605989` | Drop remote compiler cache downloads and uploads. | Unknown. The earlier 180–275 estimate assigned simulator contention to the cache. |
| `cbc1588` | Wait for the same simulator's boot once per check. | 15–60 across the four iPhone commands. |
| `ac020d0` | Move the Mac mascot check from iPhone to planted faults. | 35–100 less contention on iPhone. Planted faults takes on one native check. |
| `e31d9b3` | Reuse the settled screenshot and the accessibility snapshot. | 20–60 in the first-screen audit. |
| `6e30e95` | Move factory off iPhone and run it after the performance measurements. | 30–120 less contention on iPhone. Performance takes on the factory suite after measuring. |
| `5579059` | Compile the Swift sync test runner once for three tests. | 20–60 in the factory suite. |
| `bd01436` | Compile the audit UI sources only for the fixtures that run them. | 25–90 on iPhone and performance builds. |
| `f314948` | Keep just the readings support in the audit fixtures' unit-test bundles. | 25–90 on the audit builds. |
| `bb06d37` | Move the edited Mac scene from Settings to iPhone. | 100–250 less contention on Settings. iPhone takes on one native check. |
| This report | Expose XCTest idle-wait timings. | 0. |

I expect 12–16 minutes with a saved simulator and ordinary runner behavior. The estimates describe individual jobs and overlap. The first-screen audit command alone took 470 and 550 seconds, including readings and the measurement tests. The iPhone design board and state pictures together took 452 seconds on the newer run. Those costs and variable boot times still stand in the way of six minutes. The archive key for the saved simulator is preserved. The simulator cost 17–29 seconds across download, preparation and save in the two runs. A first boot without the archive took 345–371 seconds in an earlier run. [Earlier cold run](https://github.com/benpham3206/app-workshop/actions/runs/49726347784).

The new audit log shows the Xcode start and the first XCTest start, duration for each screen and look, appearance and navigation waits, and time to build the readings tools, draw the pictures, and judge them. A wait for a screen condition includes observations and time between them. For XCTest's own idle waits, the log reports the gap until the next activity. That gap is an upper bound on the idle wait. The next GitHub run will give the first end-to-end timings for these changes.

## Second round

The next run took 21.6 minutes. The reading-tool builds took 346 seconds on the first-screen runner and 226 seconds on the planted-fault runner. Both overlapped the audits, so subtracting those numbers from the audit step would understate how long XCTest ran. The first screens reported 77 seconds of timed audits and waits. Settings reported 57, and planted Settings reported 92. The remaining time includes XCTest startup, untimed interactions, and teardown. The iPhone build crashed in Xcode before any test ran. Its earlier job logs give only the total for the unit-test command, which fell from 360 to 104 seconds between runs. [Third run](https://github.com/benpham3206/app-workshop/actions/runs/49764394322).

These estimates apply after setup with saved reading tools. They exclude a retry and include the build when it is a separate command.

| Mac | Work in seconds | Expected seconds |
| --- | --- | ---: |
| Audit | 128 build + 25 simulator wait + 320 for one XCTest walk of first screens and Settings with readings. The Settings baseline was 273. The first-screen work adds about 77, and sharing the walk removes repeated navigation and launches. | 473 |
| Planted faults | 130 build + 25 simulator wait + 160 audit + 55 measurement tests + 10 SDK rules. The planted test started 62 seconds after Xcode and recorded 92 seconds of audits and waits. | 380 |
| iPhone | 137 build + 10 simulator wait + about 300 for tests and pictures. The earlier test and picture commands totaled 332 seconds using the faster unit-test observation. Reusing the test specification across four invocations is estimated to save roughly 30 seconds. | 447 |
| Performance | 112 build + 19 simulator wait + 238 measuring. | 369 |
| Mac | About 190 for one native build and test + 212 for the factory. The native all-module check took 158 to 214 seconds in the two most useful baselines. | 402 |

The combined audit was the longest estimate, near eight minutes and above the six-minute target. The next revision set the check limit to 11 minutes. The 346 seconds was the longest observed elapsed build time for the reading tools and includes competition for CPU. A miss now records the C and Swift times, the Swift compiler phases, and module builds. The iPhone check reports Swift Testing's elapsed time and its five slowest tests. [Change to the check limit](https://github.com/benpham3206/app-workshop/commit/ed334c3).

## Third round

The compiler cache came after the simulator. In run 49770967128, a checksum and three `xcrun` calls took 294 seconds on audit after the simulator started. In run 49775051202 they took 326 seconds. Restoring tiny pass records took 122 seconds on iPhone and 151 on performance after the boot. Audit and performance had no checks to run that time. Their jobs still took 413 and 274 seconds. In the preceding run the Mac job used 169 seconds for the check step, including a 102-second app check and 59 seconds for the factory. The simulator-free job gives a baseline for how quickly the runner can work. [Run 49770967128](https://github.com/benpham3206/app-workshop/actions/runs/49770967128), [run 49775051202](https://github.com/benpham3206/app-workshop/actions/runs/49775051202).

The iPhone recorder kept seeing simulator services among the busiest processes more than ten minutes after boot. The list included `diagnosticd`, `apsd`, `amsengagementd`, `healthd`, `activitysharingd`, the Sleep, People, Health and Music widgets, `MTLCompilerService` and `ReportCrashService`. The host dyld directory stayed at tens of kilobytes throughout, and the runner had no user dyld directory at the start. The evidence points to competition from the simulated phone, and the earlier logs give no standalone compiler-cache transfer time. The recorder step itself took seven seconds before boot, including two disk usage checks and the runtime listing. That is an upper bound for that listing in that run. The planner now times `simctl list -j` on its own. [iPhone job and recorder](https://github.com/benpham3206/app-workshop/actions/runs/49775051202/job/153343373435).

The old preparation step called `simctl boot` after restoring the device. On a miss it first booted a new device with `bootstatus -b` and packed its data before starting it again. The new order restores pass records, plans the part, compiles the reading tools and the iPhone fixture if due, then restores or makes the simulator. The planner lists the runtime and device type to match the old pass. That listing does not ask for a boot. The iPhone fixture uses Xcode's generic iOS Simulator destination for `build-for-testing`. XCTest, the readings, and the pictures use the built fixture on the selected phone as before. The recorder now logs UTC boot requests and readiness for both iPhone and planted faults. [Apple's build and test commands](https://developer.apple.com/library/archive/technotes/tn2339/_index.html).

On a new archive, preparation samples the CPU of simulator runtime processes every 20 seconds. It shuts down and packs after three samples below half a core, or after ten minutes with the data it has then. The archive keeps `Library/Caches` and excludes downloaded MobileAsset data and boot sockets and PID files. The new archive key applies to each runner image. Jobs that miss that key at the same time may each prepare a fresh device before one uploads the archive. The recorder shows when they booted, how long the new archive took to make, and whether this saved time on the next boot.

`OFF` still contains `dasd` alone. The checks exercise notifications, widgets and Live Activities, and the logs show CPU use without showing what depends on it. The account, push, Health, diagnostic and widget services remain enabled until a runner can exercise each change through launches and the checks that use those system features.

With prior passes on the new inputs, expect an unchanged Mac part to finish in under a minute once assigned a runner. The unchanged workflow still has the Ubuntu jobs, including specs, which finished in about two minutes in the last run. For a full run with warm caches, expect six to nine minutes. In the recorded run iPhone passed in 411 seconds, including 171 for building, and planted faults reached its 11-minute check limit. Building ahead of boot removes the largest measured delays from setup. Savings inside XCTest and on restored devices still need a runner measurement. A cold archive adds its first boot, settling and packing. The normal test and job limits stay at 11 and 30 minutes.

## What three rounds showed

All numbers are from GitHub's free Macs, which have three cores, on December 16.

| What | Before | After |
| --- | ---: | ---: |
| Build the app with every module | up to 535 s beside a simulator | 117 to 151 s before one starts |
| A part with nothing to run | 274 to 413 s | not measured again |
| Every Xcode check, forced | 1,168 s | 965 s in run 49790354424 |
| The `mac` part, which has no simulator | | 194 s |

A simulated iPhone with iOS 27.2 keeps the Mac busy for more than ten minutes after it starts. Waiting up to ten minutes before its data was saved did not help the next boot, which still took 154 seconds, so that code is gone. The audit of every screen took 625 seconds with nothing else on the Mac. Six minutes for every simulator check is not possible on these Macs.
