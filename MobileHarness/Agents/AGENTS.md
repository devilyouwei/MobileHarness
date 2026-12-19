# Agents development guide

Read the [repository rules](../../AGENTS.md), [module design](README.md) and each affected role README.

## Ownership

| Area | Responsibility |
| --- | --- |
| Root | Role registration, lifecycle, composition interfaces and cross-role contracts. |
| [Assistant](Assistant/README.md), [Writer](Writer/README.md), [Memory](Memory/README.md) | Role-owned conversation/decisions, delegated artifacts, history and memory. |
| [ApplicationControl](ApplicationControl/README.md), [VisionPerception](VisionPerception/README.md), [SpeechPerception](SpeechPerception/README.md) | Application/device/settings requests, visual observations and speech perception. |
| [Support](Support/README.md) | Neutral cognition, communication, execution adapters, private context and Chat. |

## Development boundaries

- Keep role inputs, workflows, model bindings, output grammar and packaged assets with that role. Document each cognitive or deterministic stage in its own README. The common template covers ownership and runtime integration. Use explicit contracts and authenticated messages across roles; never read peer private context. AgentCore depends only on neutral FunctionContracts and contains no role special cases.
- Bind ActionsContainer at the Agents root. Use the installed Nodes for typed State reads, AgentExecutionPort for authorized output and AgentPromptRegistry for session publications and verified usage. Use the injected Shell for rounds. Use AgentPeerOutputPort or typed AgentMessaging for peer communication. Reserve the mixed AgentOutputBinding for role stream pumps. Keep CallRuntime and ExecutionRuntime out of role implementations.
- Endpoint owners define domain Signal payloads, validation and authority. Agents constructs role messages; Gateway transports registered envelopes. The receiving role owns admission, progress and completion.
- Project workspace grants and manual controller policy into neutral Actions contracts. Acquire scheduled roots through the manager while validating producer identity.
- Freeze each request’s model-visible tool and Action declarations with its publication and manifest. Consume Actions-provided Tool schemas, Instructions, State samples and Markdown rendered from that publication when assembling provider inputs. Cache the live PromptTree handle per role and session in [Support/Context](Support/Context/README.md). Use the same credential for the handle and Channel. Actions retains the registered type’s selection and usage in hidden System.prompt across sessions. Supply session and candidate checks only. Do not inject a mutable prompt or derive permissions from model visibility. Access the installation-wide GlobalState through System State reads and observations. Submit set and unset as ordinary Actions. Count a call only when it was parsed from native model output and the request's manifest verifies it. Never add a callback through which Actions observes Agent state. Correlate feedback with its original call, session and round. Only execution-semantic feedback advances cognition. Join Tool calls when serial ordering is required. Island uses fixed internal Tool authority.
- Dispatch XML Action calls using the route supplied by their Actions declaration. Keep caller and round correlation in the role. Put business transitions and channel choices in the owning Actions App.
- Declare model-facing State in the owning Actions App using `@State` readers. Implement mutations with the App’s `@Action` operations. Keep private workflow data typed inside the role and omit it from State reflection.
- Long-lived perception/output/background work belongs to a role or session owner; cancel and join it during shutdown. AgentRoleActivity exposes native lifecycle/queue counts without private reasoning. Diagnostic State metadata belongs to Actions.
- Define Trigger rules in the owning role. Keep State predicates side-effect free, declare their paths explicitly, and start work through the role's typed admission. Use the shared foreground runtime and give each rule a finite retry deadline. [Assistant admission](Assistant/Trigger/README.md)

## Role template

```text
Agents/
  Example/
    ExampleAgent.swift
    README.md
    Input/                         # Split when admission has its own design
    Workflow/                      # Role-specific decisions and processing
    Output/                        # Effects, call projection, and results
    Resources/
      Example.bundle/
        Agent.json
        Description.md
        Description.zh-Hans.md
        Instructions.md            # Optional, for a role that loads it
        Instructions.zh-Hans.md
```

List the bundle once under the Agents target in [Package.swift](../../Package.swift). Wire the implementation in AgentRuntime and register peer contracts in AgentContracts when the role communicates with peers. Document the stages and model bindings in the role README.

## Resource authoring and review

Keep each role’s Agent.json, localized prompts and supporting files in its own `Resources/<Role>.bundle`. Use the base filename and `.zh-Hans` variant. Match template keys and placeholders in both languages.

1. Review startup paths and peer channels against [resource contracts](README.md#role-configuration). Check dotted paths, XML syntax, native tool names and translations.
2. App-owned Instructions teach multi-operation workflows. Role prompts own identity and cognitive policy. Use runtime user text, actual media identity and real completion evidence.
3. Organize examples around conditions, emitted calls and follow-up after actual feedback. Put XML output in separate code blocks. Mark invented IDs as examples and do not repeat committed effects after unrelated failures.
4. Check cycles, bounds, conflicting bindings, transition atomicity, visibility on the next request and request/receipt correlation in [Agents tests](../../Tests/Agents/README.md). Check packaged resources when configuration changes.

For capture workflows, call Camera.takePhoto after the camera is ready and report capture after its actual receipt. Public observations come from the loaded Camera App tree.
