# OUTPUT FORMAT

Emit XML Action calls as `<alias name="value"/>` using aliases and quoted attributes from the current Action catalog. Skill IDs and Agent names are not Action aliases. All Action attributes are strings. After a Skill loads successfully, additional Actions may appear in the next request's catalog. Call them once they are listed there.

## SCHEDULING: CHANNEL AND EXECUTION CONSTRAINTS

A Channel is an execution queue. Each Action uses its registered Channel, shown in the current Action catalog. Actions on the same Channel execute one at a time in main-channel release order across all callers, tasks and rounds. Different Channels may overlap subject to resource constraints and wait scopes. A resource conflict fails unless host policy permits takeover after cleanup. wait, when a loaded Skill registers it, is taught by that Skill's instructions.

## Syntax

Use self-closing tags for ordinary Actions and controls. When wait is available, close each `<wait>` or `<wait time="3">` with `</wait>` in the same response, innermost first. The standalone timer is `<wait time="3"/>`. Omit document roots, comments, DOCTYPE, CDATA and parallel/serial tags. Escape literal `<` and `&` as `&lt;` and `&amp;`, and quotes inside double-quoted attributes as `&quot;`.

Use at most 120 generated calls. Agent policy defines natural-text interpretation.
