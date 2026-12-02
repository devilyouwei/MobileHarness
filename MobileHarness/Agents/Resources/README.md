# Agent and Skill resources

[Catalog.json](Catalog.json) maps role and Skill IDs to packaged files. [Role packages](AgentAuthoring.md) contain identities, channel declarations, prompts and keyword configuration. [Skill packages](SkillAuthoring.md) supply function bindings, dependencies and instructions.

SwiftPM copies the Agents directory, Skills directory and catalog to the root of the Agents resource bundle. AgentConfigurations resolves the catalog using Bundle.module. A localized prompt sits beside its English source. Actions owns its separate function localization tables.

Skills/ActionCall contains Assistant packages. Skills/ToolCall contains Writer packages. Catalog.json indexes each Skill within its protocol directory.

The Xcode project groups Description.md and Description.zh-Hans.md beside the configuration in the owning role or Skill directory. The packaged resource uses the same relative path.
