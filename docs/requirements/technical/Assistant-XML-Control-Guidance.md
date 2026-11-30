# Assistant XML Control guidance

The November 30 protocol comparison found two failures in both models' XML baseline. A conditioned quiet request also generated an expression or listening Action. An island-status request guessed a state source or skipped the read. The same state read worked when the user supplied the exact path.

Update the Assistant-owned English and Simplified Chinese Controls guides. Teach one silent `state.set` for a request to listen quietly until a specified condition, and distinguish it from ending listening. Make the existing `ui.island` read path discoverable when the user asks about an activity and current facts are insufficient. Use returned data before choosing a dependent Action.

The Controls README describes this guidance. The existing Assistant request composer, state resolver, quiet trigger and XML protocol are sufficient. The experiment runner owns synthetic feedback and focused model validation. Recheck the two original inputs alongside ordinary listening shutdown and an ordinary expression to cover the adjacent behavior. Record real-model results separately from offline and build checks.
