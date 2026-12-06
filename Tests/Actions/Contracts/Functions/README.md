# Function contract unit tests

This test target depends only on FunctionContracts. Test code uses Foundation and Swift Testing. It requires no Agent, execution scheduler, UI scene or device.

[FunctionContractTests](FunctionContractTests.swift) covers callable inputs, reporting, business references and fixed and dynamic timeout validation. The tag-form contract requires an ordinary run method and permits paired behavior only as an additional form; the retired paired-only value is rejected. Phase parameter coverage checks that each handler rejects its own missing inputs while tolerating unused arguments. Optional native attachments and downstream transport behavior have separate integration coverage.

[ActionCapabilityTreeTests](ActionCapabilityTreeTests.swift) uses the production module builder and an in-memory window fixture. It checks workspace/file and settings/Bluetooth parent/child fixtures with independent Action and State visibility, scoped workflows, exact-selection unloading, exact leaf selection and State-only access after Action pruning. It also checks flat App loading without an intermediate Module as well as generic exact Action, State and nested Node loads, nested siblings and conflicting leaf paths, independent descendant retention, state-only branches, required and startup nodes, isolation, reauthorization and invalid paths. Host startup coverage combines host and role paths, prunes missing grants, and rejects an unknown configured path. A canonical-path prompt fixture checks indentation, localized descriptions, ancestor-only navigation, localized child summaries, root-level business Actions, result descriptions, parameter constraints, read-only State schema and unloaded sibling visibility. The UTF-8 boundary tests cover the complete default context above 16 KiB and both sides of an explicit byte budget. Global dictionary cases cover the named State, empty and populated maps, immutable captured views, sampling and value suppression. Recursive count cases include direct/root session State counted once per reader, unexpanded descendants, grant-pruned Actions, State-only branches, deep loads, unload stability and the independently disabled subtreeCounts option. Rendering metadata or counts must never invoke the fixture's State reader. The sampled prompt test reads a mounted projection and checks its shared audio attachment and textual reference.

The failure fixture checks the error string under its State path, the healthy sibling’s value and media, and cancellation of a request during sampling.

Bounded mount fixtures exercise pressure ranking, idle expiration, pinned startup paths, exact-path loads, independently selected descendants and late admission after reloading. The parent/child fixture checks sampled Markdown and the callable catalog after both automatic parent eviction and explicit parent unload from the same starting state. Caller-session fixtures verify publication-driven expiration, isolated usage and generation fencing after close/reopen.

Run the tree suite independently with `swift test --filter ActionCapabilityTreeTests`.

Multimodal contract fixtures cover original image/audio bytes and descriptions, ordinary property conversion and the association between full Markdown and the separate media collection. Synthetic fixture bytes do not establish native image/audio acceptance.

Final context fixtures verify both output protocols from one sample, preassembled descriptions, raw bytes, unique references for repeated media IDs, shared State visibility without a caller binding or State grant and removal of unloaded media. Existing granular interfaces remain covered independently. Swift tests require a separate compiled run; source parsing is not execution evidence.

Optional-guide fixtures cover exact-language selection, English fallback independently at parent and child Nodes, absence/blank-guide omission, the Instructions option and removal of child teaching after unload.

The weight replay compares `recency` and `promptBytes` with identical requests and fixed State values. It measures mean published UTF-8 bytes and reloads within eight publications, including a trace that revisits the larger node. Separate cases cover incoming-child overlap and preservation of higher-frequency selections.

The snapshot query fixture compares UTF-8 measurements with rendered Markdown across full, subtree and release queries, verifies a single set of State reads, and covers localized navigation, overlaps and managed role isolation.
