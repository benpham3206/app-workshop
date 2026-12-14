# Privacy and security plan

The rows below come from the selection in `product.json`; `docs/engineering/RESOLVED-PLAN.md` says which module declares each one. Finish each row, and add a type under `data` in `product.json` when the app collects more.

Record each data type the app collects, stores, shares, or deletes; the purpose; storage location; retention; permission; and user control. Review included third-party SDKs and required-reason APIs before distribution.

| Data or capability | Purpose | Storage or recipient | User control | Declaration |
| --- | --- | --- | --- | --- |
{{PRIVACY_ROWS}}

## Crash reports

The Apple starter starts with Save Crash Reports off. The person can turn it on in Settings.

- While saving is on, MetricKit can deliver crash and hang reports. The app keeps only reports for problems that began after the person turned the switch on.
- The app stores them in a crash reports folder in Application Support. It asks the system to exclude the folder and each report from backup. If it cannot confirm the exclusion, it does not keep the report. Apple describes the exclusion as a guide for the system. [Backup exclusions](https://developer.apple.com/documentation/foundation/optimizing-your-app-s-data-for-icloud-backup), checked 2026-12-13.
- The person picks a report to send through the share sheet. The starter does not send reports on its own.
- Turning the switch off unsubscribes from MetricKit and deletes saved reports. If deletion fails, Settings shows the failure and the app tries again.

Start with Apple's definition of collection. Check whether you or a third-party partner can access data sent off the device for "a period longer than what is necessary to service the transmitted request in real time." Record the recipient and retention for each channel. Someone sharing a file with their own recipient does not in itself give you or a partner access. [App Privacy Details](https://developer.apple.com/app-store/app-privacy-details/), checked 2026-12-13.

If you collect crash reports, treat them as Crash Data. Before choosing optional disclosure, check all of Apple's conditions on the actual submission.

1. Verify that you do not use the data for tracking. Check for links to third-party data for targeted advertising or ad measurement and for sharing with data brokers.
2. Verify that you do not use it for Third-Party Advertising, your own Advertising or Marketing, or Apple's Other Purposes category.
3. Verify that collection is infrequent, optional, and outside the app's primary functionality.
4. Verify that the person submits the data in the app's interface. Make it clear what data the person will submit. Check that their "name or account name is prominently displayed" in the submission form alongside the data and that the person affirmatively chooses to submit it each time.

Disclose collected Crash Data if any condition is missing. Compare the submission UI, privacy policy, and App Store Connect answers. Review those answers again if where reports go or how you use and retain them changes.

Review the crash reports you access in Xcode's Organizer under the same collection definition. Apple handles the system analytics setting that lets people share them.
