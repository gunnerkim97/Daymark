# Private draft design and verification

## Why a separate editor

[Presidio’s pseudonymization example](https://presidio.dataprivacystack.org/samples/python/pseudonymization/) demonstrates reversible substitutions through a mapping and calls out a risk of sharing the mapping across workers. Daymark gives each request its own random prefix. Each occurrence receives a separate marker, even when the protected values match. The original and its local restoration map have no Codable conformance. The transport accepts a separate type that holds just the masked message and its reviewed HTTP destination.

[Presidio’s detection guidance](https://presidio.dataprivacystack.org/) describes why automated detection can miss sensitive content. The app uses a few local patterns for suggestions. A person chooses and reviews the actual marks. Protecting an exact repeated phrase leaves its alternate spelling, case and other contextual clues for human review.

The editor uses [AppKit text views](https://developer.apple.com/documentation/AppKit/NSTextView) for selection and keyboard control. The field has a separate undo manager, clears it on removal and disables automatic replacements, predictions, checking and [Writing Tools](https://developer.apple.com/documentation/appkit/customizing-writing-tools-behavior-for-system-views) where available. Daymark’s explicit draft copy buttons request [currentHostOnly](https://developer.apple.com/documentation/appkit/nspasteboard/contentsoptions/currenthostonly). Other apps can read a local clipboard. Normal user-initiated text copying and other macOS services have their own behavior.

## What to test

- Run **scripts/check-core.sh** in two time zones. Exercise partial Unicode selections, repeated composed and decomposed spellings, manual edits, marker reordering, extra wrappers, cross-line moves and replies from a different request.
- An injected transport captures the exact masked message. The test inspects an HTTP request body and rereads the saved AgentRun from an independent database handle. It checks usage, absence of each protected fixture string and rejection of stale profiles, attachments and CLI destinations.
- **Tests/CLI/private_drafts.py** checks the history projection through the CLI and both read-only MCP revisions. The marker flag identifies those runs. Only the full run includes the masked request and result. A client cannot retrieve the restoration map or submit an unmasked private draft.
- **scripts/check-ui.sh** uses an invisible native window, synthetic text and an offline sample. Test selecting with the keyboard, reviewing before sending, changing wording, resuming from four widget widths, turning off Agents, disabling the module and reopening the database.
- To inspect desktop layouts, run the commands below. They use fictional text and a simulated connection. The preview guard blocks clipboard changes and real sends.

~~~sh
DAYMARK_PAGES=drafts,draftCompose,draftPreview,draftSend,draftReview,draftChanges,draftError,draftMini scripts/preview.sh drafts 1220 832
DAYMARK_LONG=1 DAYMARK_DARK=1 DAYMARK_LAYOUT=horizontal DAYMARK_PAGES=drafts,draftSend,draftReview scripts/preview.sh drafts-dark 610 555
~~~

Review remains a human decision. A sender can be inferred from unmarked text, and a server can guess hidden values. The editor controls the message Daymark submits and the values it restores locally. It cannot validate a provider’s retention policy, detect every introduction of sensitive information or prove a rewrite preserved meaning.
