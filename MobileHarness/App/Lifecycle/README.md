# Application service lifecycle

ApplicationLifecycle starts and stops an injected graph of ManagedService values. Each service declares its dependencies, background continuity and lifecycle callbacks. The graph validates its 64-service bound, unique IDs and acyclic dependency order before starting any service.

```mermaid
flowchart LR
    Check["Validate graph"] --> Start["Start in dependency order"]
    Start --> Running["Open running scope"]
    Start -->|failure| Partial["Stop partially started service"]
    Partial --> Undo["Stop started dependencies in reverse order"]
    Running --> Stop["Invalidate, join workers and stop in reverse order"]
```

One worker reconciles foreground state. It retains the latest requested visibility and a pending suspension, so a rapid return to the foreground still finishes required cleanup. Running services that declare background continuity receive scene changes. Startup rollback and root stop invalidate the whole graph. Failure retains the primary error and individual cleanup errors.

ForegroundPreparation runs readiness steps serially and rechecks the set after preparation. A generation fences late results. Invalidating or replacing a plan joins its worker before starting another one. Model owners report actual loading through the step callback. ApplicationSystemDelegate forwards system events, including background URL-session completion and expiration of a continued processing task.
