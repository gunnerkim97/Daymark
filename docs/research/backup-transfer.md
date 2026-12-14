# Backup and transfer research

A person leaving a work account needs to see what a copy contains, where the old Mac is still required, and how to prove a second copy can be read. These are separate questions.

## Product decisions

- Apple’s [Time Machine backup guide](https://support.apple.com/en-us/104984) makes the most recent backup visible and discusses keeping the destination private. Its [manual verification guide](https://support.apple.com/guide/mac-help/verify-your-backup-disk-mh26840/mac) gives network backup users a way to check an existing copy. Daymark separates **Last verified backup** from **Verify file…**. It records no path and never polls an external drive.
- SQLite’s [VACUUM INTO documentation](https://www.sqlite.org/lang_vacuum.html) describes a consistent copy and the possibility of an interrupted write. Daymark stages the snapshot privately, checks integrity before making the final name visible and re-reads the destination bytes. The [integrity check](https://www.sqlite.org/pragma.html#pragma_integrity_check) covers database structure. A separate trial import through the product’s own validator tests portable recovery and counts.
- The Ubuntu project’s [verification guide](https://ubuntu.com/tutorials/how-to-verify-ubuntu) separates checksums from signature verification. A personal archive has no publisher signature. Daymark lets the owner compare a known SHA-256 across Macs and does not infer the file’s origin from a digest.

## Test boundaries

Core fixtures exercise current changes from a second SQLite connection, unchanged counts after edits, local-only records, disabled selections, missing links, stale file replacement, playbook recovery, metadata privacy, oversized input and comparison errors. Native checks use an invisible window and replace file pickers with counters. They cover compact actions, the transfer steps, the difference between checking and importing, and the optional checksum match.

A separate synthetic scale check exercised a 10,000-task backup and a database over 64 MiB. The larger file was saved with a clear recovery limit. Its matching copy passed and an altered copy failed. Tests used temporary folders without live accounts. Physical drive removal, power loss and third-party folder synchronization require separate testing.
