# Measuring connection history

**What can previous work tell me about my next request?** A useful comparison needs visible differences in workload and a path back to the actual result. The existing [Usage](../Usage.md) view answers questions about volume, estimates and targets. [History](../ConnectionHistory.md) uses the same runs to show how often a connection finished and how long comparable completions took.

## Evidence and choices

- Microsoft explains why a longer answer can raise total latency even when a model generates text at the same rate. [Azure OpenAI performance and latency](https://learn.microsoft.com/en-us/azure/foundry/openai/how-to/latency) distinguishes elapsed time from the wait for the first token. Daymark pairs median wall time with output size. Its local start and finish timestamps include CLI and tool work. They cannot isolate model throughput.
- Google separates reliability, the initial wait and token throughput in its [model monitoring dashboard](https://docs.cloud.google.com/gemini/platform/models/model-observability). Daymark shows connection outcomes apart from elapsed time. A failure may happen during setup before the provider ever receives a request. A provider may also return a different model ID from the requested alias. Assigning all failures to a returned ID would be misleading.
- Google documents a case where failed requests have no usage object in [inference metadata logging](https://docs.cloud.google.com/gemini/platform/models/capabilities/inference-metadata-logging). Daymark includes failures in the outcome counts even when usage is absent. Filtering by reply size narrows only the completed timing sample. The display distinguishes missing data from a reported zero.

## Limits

The median reduces the influence of isolated long runs. A single observation still has a median, so each row gives the sample count and opens its underlying attempts. The reply ranges are convenience filters. Tokenizers, prompt length, reasoning, tools, hardware and server load can vary even for the same role and task. The report assigns no quality score or price and makes no automated routing decisions.
