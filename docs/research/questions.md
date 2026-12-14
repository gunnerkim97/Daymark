# A durable question for an external worker

[LangGraph interrupts](https://docs.langchain.com/oss/python/langgraph/interrupts) illustrate a useful contract. A worker can stay paused while an external decision arrives much later. Its saved state and thread identifier make it possible to continue from that point. Daymark records a question associated with one report sequence. The cooperating process owns its own progress and explicitly records the next step.

[Model Context Protocol elicitation](https://modelcontextprotocol.io/specification/2025-11-25/client/elicitation) separates form requests from sensitive exchanges and requires a participating client. Daymark targets trusted local processes that may exit while a person is deciding. The mailbox uses separate local commands to ask and collect. MCP receives aggregate counts only. No worker account, shell session or model connection is resumed by an answer.

The original multiple-worker scenario called for an exact identity test. Two names that look similar can refer to different editions or measurements. A shared choice therefore has an opaque identifier, immutable revision and optional project constraint. Each direct question gets a separate group. A frozen review checks every member again under a single database transaction. The worker can explicitly collect a receipt once and repeat the read after a restart. A receipt proves collection, never progress.

Verification includes same-title choices, a changed revision, a moved task, a new recipient after preview, a cancellation during review, a partial withdrawal attempt and a second database connection. The desktop practice sheet invokes the same service with temporary data.
