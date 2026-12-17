# Stored data

- Give each persistent file or database a store case or registry entry. Require an explicit answer for protection, backup, erase, and export in the same place. Prefer exhaustive switches where the language can enforce them. Add a store in a scratch change and check that missing answers fail the build or a registry check.
- Make the write durable before telling the caller it succeeded. Test a cut or failed write and a restart with both old and current data. Keep the prior readable version when a write fails.
- Check the on-disk inventory after erase and reopen the exported file. Include attachment sidecars such as transcripts and thumbnails in the inventory so they cannot survive erase or vanish from export. Inspect the actual file protection and backup attributes at the final path. Check restore from one backup when the app promises recovery.
