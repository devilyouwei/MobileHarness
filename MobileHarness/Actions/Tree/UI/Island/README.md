# Island activities

UI.Island.present creates an activity or updates its content. UI.Island.setPresentation selects compact or expanded presentation. UI.Island.end ends an activity. UI.Island.current reads the existing local and system presentation state.

[UIIsland](UIIsland.swift) binds the annotated interface. [IslandActivities](IslandActivitiesCommands.swift) resolves activity references and derives ownership from the trusted invocation. The presentation service validates revisions and returns the local and system outcomes. Producers retain their activity across prompt unloads and join cleanup when their own work ends.
