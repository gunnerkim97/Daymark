# Agent playbooks

Keep instructions you use repeatedly and fill in the parts that change. Try **⌘K → Agent playbooks** or open **Agents → New run → Playbooks**. **Use playbook…** in a task menu starts a draft with that task attached. No connection is needed to fill in a playbook.

![A focus plan with 45 minutes and a cover selection goal highlighted in its prompt](images/playbooks.png)

## Start a request

1. Select a starter or a saved playbook. Search by title or role.
2. Enter the values. Repeated references highlight together. Dates use `YYYY-MM-DD`, and numbers use whole values from 1 through 999,999.
3. Choose **Use in draft**. If you already typed a request, **Replace prompt** changes the instructions and the role. **Restore prompt** brings back the previous text and role in that draft. Your selected task, notes, conversation history and connection stay attached.
4. Read and edit the result. Check your attachments and destination in **Preview request**. **Run** contacts that connection and may incur charges.

## Make one your own

**Customize** copies a starter. Choose **New playbook** for a blank one or **Save draft as…** to start with the current instructions. Each saved playbook has a name, one role and the text you write. Change any details that should vary into named inputs. For example, a weekly summary might use the following text.

> Write an update for {{Audience}}. Give the outcome first. Name one item that needs a decision by {{Due:date}}. Keep it under {{Words:number}} words.

Choose **Add input** to append one or type it in place. Input names are case-sensitive, accept Korean and can contain spaces. Use the same type for every occurrence of the same input. Use up to eight distinct inputs, each up to 4,000 characters. The finished prompt can use up to 16,000 characters. Daymark substitutes each value once. It does not open files, resolve URLs, evaluate commands or read the clipboard.

**Save** keeps the instructions exactly as authored apart from trimming outer whitespace. If you save a filled draft as a new playbook, any names or other details in its text will be saved too. Replace them with placeholders first. Attachments, connection settings and history are never included automatically. In **Settings → Data & tools**, choose **Agent playbooks** when [exporting a workspace](Portability.md) to move your personal collection. A starter stays available after deleting a customized copy.

## CLI and MCP

Read-only clients can call `playbook list`, `playbook show` and `playbook preview`. Write access also exposes `playbook add` and `playbook update`. Updating requires the complete definition and the `ifVersion` from the last read. Starters are read-only.

```sh
"$DM" playbook list --query planner
"$DM" playbook show --id "$BOOK_ID"
"$DM" playbook preview --id "$BOOK_ID" --values 'Minutes=45,Goal=select the cover image'
```

For commas and line breaks use `--json -` and a JSON array of `Name=value` strings under `values`. Supply a playbook ID and optionally `ifVersion`, `task`, `noteIDs` and `profile`. Reading the preview never calls a provider. Check its exact `message` before using the `request` object.

With a profile selected, the preview includes the model, destination and a digest covering the filled request, message and connection. Passing the returned request, including its digest, to [agent run](CLI.md) rejects changed context before the run is created. Unchanged requests may be used again and each submission can incur charges. The digest checks for changes. The separate permission to call models still applies. Without a profile the request works as input to `agent preview`.
