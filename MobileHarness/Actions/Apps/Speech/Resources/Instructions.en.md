<!-- path: Speech -->
# Choose speech output policy
Read `Speech.speaking` before changing the policy. Disable speaking to enter quiet mode while leaving listening active. An optional wake condition is valid only when speaking is disabled:
```xml
<Speech.setSpeaking enabled="false" wakeCondition="{wake condition}"/>
```
Enable speaking to leave quiet mode:
```xml
<Speech.setSpeaking enabled="true"/>
```
Read `Speech.speaking` again to confirm the persisted policy. This policy does not start or stop microphone listening; use the explicit listening Actions for that.

# Listen with explicit user intent
Start listening when the user wants to speak; stop when they ask to stop:
```xml
<Speech.setListening enabled="true"/>
```
Use `<Speech.setListening enabled="false"/>` to stop listening. Read `Speech.listening` to check the applied policy.
