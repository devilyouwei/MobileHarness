<!-- path:  -->
# Discover and load capabilities
Choose an App from the child summaries. Loading changes the context available on the next request; first inspect the newly exposed Actions, States and children. Use exact dotted paths for deeper Nodes or individual members.
```xml
<load path="Artifacts"/>
```
After inspecting its child description:
```xml
<load path="Artifacts.Files"/>
```
Use only advertised XML attributes. Self-closing tags invoke ordinary Actions; opening/closing tags are available only when the declaration advertises paired calls. Escape attribute text such as `&` and `"` as `&amp;` and `&quot;`. Values written as `{name}` in guides are placeholders: replace them with actual user input or observed results.

# Coordinate and keep context
A timed wait delays this source; an empty paired wait joins preceding work. A paired body joins its enclosed work. These forms do not manufacture successful completion.
```xml
<wait time="1"/>
<wait></wait>
```
Use set to store a short string in GlobalState. The next request includes the updated dictionary. Use unset to remove the key.
```xml
<set key="selectedMedia" value="{mediaID}"/>
```
Later, when the value is no longer needed:
```xml
<unset key="selectedMedia"/>
```
Send a message to another Agent with its actual identifier. A successful receipt confirms delivery only:
```xml
<send agent_id="{agent identifier}" text="{message}"/>
```
Use unload to remove a capability subtree, not to close a native window or disconnect a device. Use the owning App's explicit operation for those effects. Prefer semantic Actions over generic GUI input, and use receipts and current States before claiming success.
