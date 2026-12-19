# Compile-time Action, State and Event macros

The Node expansion supplies typed request factories, State keys and event keys. Action and State declarations carry the optional hidden flag into the installed directory. The flag controls model visibility independently of native access. The build index assembles the generated namespaces under `System`. Each first-level App also has a top-level Swift alias. `AgentTask` and `System.AgentTask` denote the same App. The macros retain each declared wire path.

[BehaviorDefinitions](BehaviorDefinitions/README.md) generates Node definitions, Action factories for instance methods, typed event publishers and subscription keys, and bindings for shared readers and managed StateField values. Each Node supplies its stable path and documentation table. Nodes collect declarations and bind members to their owning instance. The host supplies protocol bindings, scheduling, authorization and resource admission.

State readers publish typed declarations for explicit projections. The structured State macro derives field names, types and limits at compile time. The reader’s doc table supplies field descriptions. Both macro families are independent of UI, devices and Agent sessions.

[ActionAppIndexPlugin](ActionAppIndexPlugin/) attaches a build command to the Actions target. The plugin scans Actions/Tree once for the System root resources and child App entries. SystemActionApp binds the root separately. The plugin discovers app entry files recursively. Each workflow Markdown file declares its logical path in its header. The generated Swift index references concrete compiled app types.

The build plugin also packages the apps’ English and Simplified Chinese string catalogs into language-specific Foundation tables. Nodes select the documentation table through `doc`; State members inherit it and Actions may override it.
