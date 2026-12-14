# Reusing agent instructions

[OpenClaw skills](https://docs.openclaw.ai/tools/skills) make named procedures discoverable. The [Hermes skill system](https://hermes-agent.nousresearch.com/docs/user-guide/features/skills/) separates reusable instructions from the details of a particular incident. A good procedure should be easy to find again without searching an old conversation for it.

[Anthropic’s prompt guidance](https://docs.anthropic.com/en/docs/build-with-claude/prompt-engineering/prompt-templates-and-variables) describes the value of separating instructions from variable inputs. Daymark highlights substitutions in the complete draft. One input can fill the same value in several places. A person can compare the highlighted text to their original intent before considering any provider.

Daymark uses a text-only format. A personal playbook is portable and has no tool permissions, background schedule, hardcoded destination or implicit context. Attachments belong to the current draft. It is possible to start from a saved playbook with no model installed and inspect what the agent would see. Provider selection and approval happen in the existing run composer.
