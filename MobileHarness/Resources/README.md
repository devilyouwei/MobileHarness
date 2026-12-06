# Resources — Application Assets

[Development guide](AGENTS.md)

## Responsibilities and boundaries

The App target packages the icon catalog and privacy manifest from this directory. [Agents](../Agents/README.md#role-configuration) packages each role’s configuration and prompts in that role’s bundle. [Actions](../Actions/Tree/README.md#static-resources) packages function translations. ModelKit manages downloadable artifacts.

## Upstream and downstream

```mermaid
flowchart LR
    Build["Xcode build"] --> Resource["App resources"]
    Resource --> Bundle["App bundle"]
    Agents["Agents resource bundle"] --> Bundle
    Actions["Actions resource bundle"] --> Bundle
```

## Internal resource flow

```mermaid
flowchart TB
    Assets["Assets.xcassets · AppIcon"] --> AppBundle["App staging"]
    Privacy["PrivacyInfo.xcprivacy"] --> AppBundle
    linkStyle default stroke:#64748b,stroke-width:1.5px
```

## Packaging contract

Module resources are copied by their own SwiftPM targets and read through `Bundle.module`; App does not inject resource roots. The bundle contains source declarations and license notices, not model weights. Build staging uses [license notices](../../docs/licenses/README.md). `PrivacyInfo.xcprivacy` and the asset catalog supply platform declarations. Original icon artwork is retained separately from the selected build icon. The final app resource verifier checks exact source bytes and missing or stale resources in the Agents and Actions bundles.

## Related design

[Parent design](../README.md) · [Assets.xcassets](Assets.xcassets/README.md) · [Models](../ModelKit/Support/Config/README.md)
