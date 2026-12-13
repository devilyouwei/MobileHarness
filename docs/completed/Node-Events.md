# Typed Node events and Speech integration

## Scope

Extend the authoring macros in Macros/BehaviorDefinitions and Actions/ActionMacros.swift with private @Event properties, typed public keys and instance bindings. FunctionContracts owns the bounded multicast source, subscriptions and installed tree lookup. CapabilityModule, BehaviorAssembly and CapabilityModules carry bindings into ActionCapabilityNode. ActionsContainer ends subscriptions even on shutdown failure. Trusted native hosts obtain access through the installed tree. Events never execute as Tools or publish directly to Gateway.

## Semantics

A declared literal name and Sendable payload define a canonical address. Validate names, duplicate bindings, ownership, payload identity and capacity before use. Subscribers attach synchronously before work, receive future values only, and can cancel independently. Deliver ordered values to each bounded queue, fail the slow listener on overflow, and coalesce provisional updates only when requested. Producers publish synchronously from operations, committed mutations or callbacks. Neither observation nor reading State starts work. Event delivery must not turn a completed operation into a failure.

## Speech

Use the approved Recognition and Synthesis children of Speech with independent bilingual Resources catalogs. Bind their event sources to the same SpeechExecutionEndpoint as the live voice session. VoiceSessionCoordinator and SpeechReplySession supply those owners to SpeechPerception and SpeechSynthesisQueue. Publish listeningChanged from committed listening revisions and local shutdown. Emit admitted recognition turns and revisions after generation checks, with final, failure and cancellation boundaries. Emit synthesis progress and outcomes separately from playback. Keep existing controls, PCM transport, provider lifetimes and peer messages intact. The native event surface does not grant microphone control.

## Verification

Update the macros, architecture, Actions, Contracts, CapabilityTree, Tree, Speech, SpeechPerception and test READMEs. Cover typed and dynamic lookup, isolation, overflow, cancellation, shutdown and Speech delivery in ActionAuthoringTests, SpeechPlaybackTests and the SpeechPerception VoiceTests fixture. Run scripts/check.sh and scripts/build-ios.sh. Record fixture and native evidence separately.

## Delivery on 2026-12-13

The macro, native subscription API and two Speech Event nodes were delivered together. See [verification and limitations](../validation/Node-Events.md).
