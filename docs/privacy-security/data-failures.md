# The person's data, failures

Write these checks before the change. They run against the generated app on an iPhone Simulator and a Mac, and against the files the factory writes.

A person keeps their results and answers through an update and a lost phone, can take a copy, and can erase everything.

- A person updates an app made with the 0.2.1 starter and their results are gone. Gate: a file written by the 0.2.1 code, kept as a fixture, opens with every entry, id, title, and date. Kind: offline.
- A person updates and the first run asks them again, or an answer is gone. Gate: a 0.2.1 answers file opens with every answer and its finished state. Kind: offline.
- A newer build wrote the file, and this build moves it, writes over it, or shows an empty list. Gate: after opening, starting, erasing nothing, and relaunching, the file is byte for byte the same, the screen says the results are safe and what to do, and Start is off. Kind: offline and review.
- The update stops halfway through a write and results are gone. Gate: a cut before, during, and after each step of the migration, then a relaunch, shows every entry. Kind: offline.
- A file that cannot be read, such as one on a locked device, reads as empty and the next save replaces it. Gate: an unreadable file is byte for byte the same after a save. Kind: offline.
- A second file that cannot be read replaces the first one that was set aside, so the earliest copy of a person's data is gone. Gate: three files in a row that cannot be read leave three copies, each byte for byte as it was, up to the limit, and the export and Erase Everything reach each one. Kind: offline.
- A result or an answer arrives after the device locks, and the app refuses to save it because it cannot read the old file now. Gate: with reading closed and writing open, a save lands. A file that could not be read at launch stays byte for byte the same through every later change. Kind: offline.
- The export leaves something out. Gate: a ten-line script outside the app finds every entry and every saved answer, and every store that holds something is in the file. Kind: offline.
- Erase Everything leaves something behind. Gate: with every store filled, the test lists each file and UserDefaults key, erases, and lists again: nothing of the app's is left. Kind: offline.
- The app writes a file that the list of stores does not name. Gate: `make check` fails with `store-unlisted` for a planted write, and the test that lists files finds only listed names. Kind: offline.
- A crash report delivered before the erase is saved after it, or a failed deletion forgets to retry. Gate: a delivery received before the erase is not saved, and a folder that cannot be removed keeps its retry mark. Kind: offline.
- Undo, or work still running, brings a result back after the erase. Gate: erase while work runs and Undo afterwards leave no result. Kind: offline.
- A reminder or a Live Activity keeps showing after the erase. Gate: no reminder request is pending. Kind: offline for the reminder, live for the Live Activity on a device.
- The confirmation does not say what will go, or promises more than the erase does. Gate: the message names each store this app has, and says it is this device. Kind: offline and review.
- The protection class in the list is not the class on disk. Gate: each written file reports the class the list declares. Kind: offline on a Mac, live on a locked iPhone.
- A result saved just after the person locks the phone is lost. Gate: the results file uses a class that allows a write while locked. Kind: offline for the class, live for the locked write.
- A screen carries words the person does not need, or is cut off at the largest text size. Gate: screenshots in light, dark, and at the largest size show each new row and message whole. Kind: offline and review.
- VoiceOver cannot name a new control. Gate: each new control is a system control with a text label. Kind: live, on a device with VoiceOver.

Evidence: the test output and the screenshots in the report. Not covered: a locked physical device, iCloud restore onto a new phone, the Apple Watch app's own results (it has no settings screen), and the Live Activity on a Lock Screen.
