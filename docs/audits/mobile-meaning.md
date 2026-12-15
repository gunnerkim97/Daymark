# Mobile Meaning search

15 December 2026 · macOS 26.6.2 on Apple silicon

The mobile search engine found the intended note among its first four suggestions for **16 of 24 English queries** and **14 of 24 Korean queries**. Every query returned suggestions, including the ones that missed the target. Open the record to verify it.

| Query language | Text search found target | First suggestion was target | Target in first four | No suggestions |
| --- | ---: | ---: | ---: | ---: |
| English | 0/24 | 8/24 | 16/24 | 0/24 |
| Korean | 0/24 | 8/24 | 14/24 | 0/24 |

Each [holdout example](../../scripts/embeddings/holdout.json) pairs a paraphrase with one passage. A fresh session per language searched 24 untitled notes containing only those passages. Distinct timestamps fix the tie order. The test checks the paired note ID after ordinary text search and again in Meaning, which excludes displayed text matches and saved links. Both installed Apple models used revision 1 and 512 dimensions.

These figures apply to this Mac and this small fixture. All questions had targets. The test cannot establish abstention on missing evidence, answer accuracy, or performance on an iPhone or iPad. The app considers up to 40 recent records in the selected filter before language matching, uses up to 240 Unicode scalars per excerpt and allows 40 encoded queries per session. Older records can fall outside the comparison.

## Repeat the check

On macOS 14 or later with Swift installed, run [`scripts/mobile/check-meaning.sh`](../../scripts/mobile/check-meaning.sh) from the repository root. The script compiles the mobile search sources in a temporary directory and runs them with network access denied and a disposable database path. It needs no simulator or personal workspace.

Injected vectors exercise privacy, filters, keyboard repairs, cancellation, invalid vectors, unavailable assets and limits. The script then prints the fixture checksum, installed model identifiers, revisions and retrieval counts. An unavailable model produces an explicit skip and exit code 77 without a download. A failed check exits 1. Retrieval counts are measurements and may change with model revisions.
