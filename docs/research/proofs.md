# A review attached to a specific image

[Figma comments](https://help.figma.com/hc/en-us/articles/360041068574-Add-comments-to-files) and [Playwright visual comparisons](https://playwright.dev/docs/test-snapshots) address two separate parts of the same workflow. The reviewer needs to identify a specific area. They also need to know whether the two images can reasonably be compared. A different rendering environment can affect what changed.

Daymark asks the reviewer to identify the intended scale, appearance and language. It checks logical dimensions, stores the exact integer coordinates, and rounds outward when mapping a region between resolutions. A moved control can get a new rectangle without changing the historical one. Every new revision requires an explicit human verdict. Working-copy hashes identify the images used in the comparison.

[Image I/O](https://developer.apple.com/documentation/imageio/cgimagesourcecreatethumbnailatindex(_:_:_:)) prepares an orientation-aware raster. A fresh sRGB bitmap keeps original file metadata out of the record. The full backup retains each image, while widgets and tools query only the issue and revision records. A small review request can pass a few issues to an agent without attaching the underlying screenshot.
