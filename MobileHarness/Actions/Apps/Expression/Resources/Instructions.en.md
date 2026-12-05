<!-- path: Expression -->
# Choose transient or persistent expression
setExpression changes the persistent base. express briefly presents an overlay and restores it after completion. To hold an overlay while enclosed work runs, use the advertised paired form:
```xml
<Expression.express emotion="smile">
  <wait time="1"/>
</Expression.express>
```
Nested express calls temporarily override the enclosing overlay; ending the inner call restores the parent's effective expression. Expression.current distinguishes base, effective overlay and transition state. Use clear only through the persistent base operation; transient express does not accept it.

# Finish and restore
A held overlay follows its Action lifetime rather than the load/unload lifetime. Cancellation joins its restoration; restoration failure remains a real failure. Request-wait and loading indicators have their own identities/revisions and need no caption. Coordinate their use with actual task progress instead of treating an indicator as a completed effect.
