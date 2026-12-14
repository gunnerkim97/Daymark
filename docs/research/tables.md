# Finding the evidence behind a number

[OpenRefine’s facets](https://openrefine.org/docs/manual/facets) let a person select a value and inspect matching records. [Observable Plot’s grouping transform](https://observablehq.github.io/plot/transforms/group) separates the grouping field from the reduction used for each bar. Table Lab combines those interactions. Selecting a group filters the records below the plot and changes the number and denominator shown above it.

[RFC 4180](https://www.rfc-editor.org/rfc/rfc4180) documents the common CSV conventions for embedded commas, quotation marks and line breaks. The [W3C tabular data model](https://www.w3.org/TR/tabular-data-model/) describes how rows, cells and typed values relate. Daymark gives each imported text record a logical number, keeps its original cell strings and applies a type only when the chosen question asks for one. This protects an identifier like 0012 and keeps a quoted newline inside its original field.

Signed bars use a common scale that includes zero. An unparseable price has a separate exclusion reason. A missing group in a later version says “Removed”. These choices let a reader distinguish zero from absent data. Saved findings cite the source version, filter, calculation, group and contributing record numbers. A separately approved summary can be read by a tool without granting access to individual rows.
