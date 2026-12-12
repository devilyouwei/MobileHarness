# Native navigation observation

[UINavigationObservation](UINavigationObservation.swift) samples an injected main-actor closure returning only approved NavigationFacts. UI.Navigation.current reports the active page, path, overlay, transition phase and availability. The host binds the reader when a UI container is present. The [catalog](Resources/UI.Navigation.xcstrings) documents its fields in both supported languages.
