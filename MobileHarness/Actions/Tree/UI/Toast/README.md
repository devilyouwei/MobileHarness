# Home notices

UI.Toast.show returns the reference allocated by HomeNoticeState. UI.Toast.visible and UI.Toast.inspect read the currently displayed notice. UI.Toast.dismiss checks that the requested reference is still visible before dismissing it. An expired or replaced notice produces a stale-reference failure.

[UIToast](UIToast.swift) binds this interface to [HomeNotices](HomeNoticesCommands.swift). Its [catalog](Resources/UI.Toast.xcstrings) supplies discovery and member descriptions.
