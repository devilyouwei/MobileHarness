<!-- path: Expression -->
# Show an emotion
Use express for a brief reaction; it restores the base expression afterwards. Use setExpression for a mood that should persist, and clear it when done:
```xml
<Expression.express emotion="smile"/>
```
To hold an emotion while other work runs, wrap that work in a paired call; the expression is restored when it ends:
```xml
<Expression.express emotion="thinking">
  <wait time="1"/>
</Expression.express>
```
Nested calls override the outer one and the outer returns afterwards. clear is only valid for setExpression.

# Loading and waiting indicators
setLoading and setReplyWaiting show progress, not completion. Pair them with real task progress and turn them off when it ends. Read Expression.current to see base, effective and overridden state.
