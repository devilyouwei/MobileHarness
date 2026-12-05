<!-- path: Artifacts -->
# Select a workspace and draft
Locate a workspace before using an unknown ID:
```xml
<Artifacts.searchWorkspaces query="{query}"/>
```
Use an actual workspaceID from the result. open presents that workspace; start begins an editing session, while resume restores recoverable work. Choose the operation matching the requested task and existing result; do not assume opening alone starts an editable draft.
```xml
<Artifacts.start workspaceID="{workspaceID}"/>
```
After the successful receipt, load Artifacts.Files for file discovery and editing:
```xml
<load path="Artifacts.Files"/>
```
Its operations share this draft and editor context. A missing workspace or busy session must be resolved from the actual failure, not by inventing another ID.

# Verify and publish
Use savepoint before a risky group of edits; retain its returned identity for diff or restore. File edits can invalidate prior rendering. Render the latest complete draft, wait for its diagnostics and inspect the preview before publishing:
```xml
<Artifacts.render/>
```
After verification succeeds, make a separate call:
```xml
<Artifacts.publish summary="{summary}"/>
```
Describe failures accurately and preserve completed work. rename/describe change workspace metadata. unload only removes capability visibility; it does not discard a draft, close its window or roll back a publication.
