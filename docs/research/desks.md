# Choosing where to resume work

[Apptorium Workspaces](https://www.apptorium.com/workspaces) organizes documents, folders, websites and apps per project. It supports choosing which resources launch. That selective opening is useful when switching between a writing session and a research session. In Daymark, the other half of the session lives in a project, note or task and in the widgets visible above it.

A desk therefore separates the Daymark view from external resources. The former can be preselected. The latter wait for an explicit review of their current addresses. Recent sessions appear on the dashboard, and duplicating a desk lets a person keep two related sets of resources without rewriting both lists.

The native file picker uses [NSOpenPanel](https://developer.apple.com/documentation/appkit/nsopenpanel). A [Foundation bookmark](https://developer.apple.com/documentation/foundation/url/bookmarkdata%28options%3Aincludingresourcevaluesforkeys%3Arelativeto%3A%29) gives Daymark a chance to resolve a moved target. A separate device, file number and creation time check rejects replacements. Modification time and size are change hints. They do not establish file integrity. Review repeats before launch and immediately before the [NSWorkspace open request](https://developer.apple.com/documentation/appkit/nsworkspace/open%28_%3Aconfiguration%3Acompletionhandler%3A%29).

Tests use temporary documents and an injected opener. They cover edited files, missing files, replacement at the same path, an interrupted selection, disabled start modules, partial failure and summary revocation. Default app behavior and website reachability depend on the user's Mac.
