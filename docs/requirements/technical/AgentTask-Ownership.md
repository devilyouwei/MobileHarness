# TODO — Move task ownership to Actions

## Scope

- [ ] Make [AgentTask](../../../MobileHarness/Actions/Tree/AgentTask/README.md) the single owner of task rules, active records, transitions, publication, cleanup and recovery. Keep the Storage module responsible for database access and transactions. Connect its repository to the Node through Actions composition.
- [ ] Initialize the Node on Actions startup, reconcile interrupted work, and populate each in-memory list from eligible records. Persist business changes inside the Node before publishing committed values. Specify cancellation, failure and shutdown ordering. Never replay interrupted work automatically.
- [ ] Remove task repositories, task mutation ports, initialization, settlement and storage injection from Agents, including Assistant invocation ports and Writer delegation. Preserve peer messaging, execution authorization, workspace checks and model correlation at their owning boundaries. Provide explicit Actions operations for runtime termination and UI presentation.
- [ ] Verify startup, repeated registration, multiple owners and conversations, failed writes, completion, cancellation, restart, history and UI consistency. Replace transitional tests and update cross-module documentation.

State itself stays in memory. Task persistence belongs to this business lifecycle. This work is independent of changing private State ownership to a Swift type.
