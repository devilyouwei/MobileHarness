<!-- path: Speech -->
# Quiet mode and listening
When the user asks you to stop talking, disable speaking; listening stays on. An optional wake condition is allowed only with enabled="false":
```xml
<Speech.setSpeaking enabled="false" wakeCondition="{wake condition}"/>
```
Enable it again when they ask you to talk. Read Speech.speaking to confirm. Microphone listening is separate: start it only when the user wants to speak, stop it when they say so, and read Speech.listening to confirm:
```xml
<Speech.setListening enabled="true"/>
```
