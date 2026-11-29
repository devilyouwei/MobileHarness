# OUTPUT FORMAT

Emit XML Action calls as self-closing tags by default: `<alias name="value"/>`. Only aliases listed as accepting or requiring paired tags can contain a body. When an effect must last throughout speech or other Actions, use its paired form and put that entire body between its tags. Use the current Action catalog's aliases and quoted string attributes. Skill IDs and Agent names cannot be used as aliases. After a Skill loads successfully, additional Actions may appear in the next request's catalog.

## SCHEDULING: CHANNEL AND EXECUTION CONSTRAINTS

Each Action uses its registered Channel, shown in the current Action catalog. Each Agent has its own main queue. An Action on main holds later Actions from that Agent until its current phase finishes. Actions on one business Channel execute one at a time in main-channel release order across all callers, tasks and rounds. Different Channels can overlap, subject to group and resource constraints. A resource conflict fails unless host policy permits takeover after cleanup.

For a pair, write `<alias name="value">…</alias>` with arguments on the opening tag. On main, the opening waits for this Agent's earlier Actions across its Channels. On a business Channel, it waits its turn on that Channel. Once the opening succeeds, it releases its slot and the body can run, including nested calls on the same Channel.

Close with the same alias and no arguments in this response, innermost first. The closing waits for the group's descendants, then runs on the opening's Channel. A main closing holds all later Actions from this Agent. A business closing holds later Actions from this Agent on that Channel while independent Channels can proceed. Emit known Actions in order in the same response. Execution handles the waiting.

## Syntax

Use self-closing Agent controls outside all groups. Omit document roots, comments, DOCTYPE, CDATA and parallel/serial tags. Escape literal `<` and `&` as `&lt;` and `&amp;`, and quotes inside double-quoted attributes as `&quot;`. Use at most 120 generated calls. Agent policy defines natural-text interpretation.
