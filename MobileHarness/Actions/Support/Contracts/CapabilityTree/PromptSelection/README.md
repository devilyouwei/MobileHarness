# Prompt Node selection

[Actions guide](../../../../AGENTS.md) · [Capability directory](../README.md) · [PromptTree](../../../../PromptTree.swift)

[PromptSelection](PromptSelection.swift) combines the role configuration, explicit commands, ordered XML access and publication. The hidden System.prompt field in StateDomain owns a PromptStateCell. Its lock serializes candidate edits across handles and checks the credential before and after the operation. A thrown error discards the candidate. Anonymous handles use independent cells.

PromptSummary exposes configuration status, startup paths, sorted dynamic paths, capacity and revision. Only configuration or revision changes schedule a coalesced observer wakeup on MainActor. Internal usage counters and measurement updates stay private. Reading the summary never renders a prompt or advances expiry. The shared directory retains no role state.

Opening a handle with the same configuration preserves measurements, load identities, frequency and recency. A changed configuration commits a new generation only after successful restoration. Reset clears usage and restores startup residency. Both operations invalidate pending samples. Only the latest publication’s originating handle can update usage and automatic loading. A pending sample can update the byte estimate only while its measurement token is current. Closing a session retires the handle. Installation shutdown discards the store.

## Residency

[NodeResidency](NodeResidency.swift) holds a startup footprint, the projected footprint and one NodeRef per visible path. Every dynamic selection has a separate identity and footprint. Contributors keep shared ancestors reachable. Expansion counts preserve required children while a parent still contributes them. Unloading removes only the requested contribution unless recursive removal is requested. Restoring a configuration remaps surviving paths to new identities and keeps their usage history.

An exact installed model Action references its owning Node. A collapsed ancestor or individually selected member does not expand that owner. A miss uses the explicit insertion path, including capacity enforcement. A hit refreshes the selections expanding the owner. Required content does not acquire a separate slot on a hit. Root commands never consume a slot. Access neither executes a command nor reads State.

## Replacement

[NodeReplacement](NodeReplacement.swift) orders accesses within each publication. Verified calls credit only the original contributors whose identities survive. Repeating an explicit dynamic load also counts. A reference with invalid arguments updates recency alone. A new publication discards old counts and releases selections idle for eight publications. Inspection and snapshot sampling leave both clocks unchanged.

The default capacity is eight dynamic paths, configurable from 1 through 128. Insertion protects the incoming path. Among the least frequently used candidates, the oldest access loses, then the lexically smallest path. The optional promptBytes policy first minimizes remaining localized UTF-8 bytes among frequency ties, preserving overlapping contributions and using the last sampled State sizes. Changing language clears those sizes. An invalid candidate or failed measurement leaves the previous selection intact.
