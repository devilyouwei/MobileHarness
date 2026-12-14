# Compile-time Action, State and Event macros

The Node expansion supplies typed request factories, State keys and event keys. The build index assembles the generated namespaces across source files under Nodes.

[BehaviorDefinitions](BehaviorDefinitions/README.md) generates Node definitions, Action factories for instance methods, typed event publishers and subscription keys, and shared readers for State properties and zero-argument instance methods. Each Node supplies its stable path and documentation table. Nodes collect declarations and bind members to their owning instance. The host supplies protocol bindings, scheduling, authorization and resource admission.

State readers publish typed declarations for explicit projections. The structured State macro derives field names, types and limits at compile time. The reader’s doc table supplies field descriptions. Both macro families are independent of UI, devices and Agent sessions.

[ActionAppIndexPlugin](ActionAppIndexPlugin/) attaches a build command to the Actions target. The plugin scans Actions/Tree once for the System root resources and child App entries. SystemActionApp binds the root separately. The plugin discovers app entry files recursively. Each workflow Markdown file declares its logical path in its header. The generated Swift index references concrete compiled app types.

The build plugin also packages the apps’ English and Simplified Chinese string catalogs into language-specific Foundation tables. Nodes select the documentation table through `doc`; State members inherit it and Actions may override it.
