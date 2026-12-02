# Resource and provider presentation

ResourcePresentationModule binds actions that display resource inventory, provider results and classified failures. The handlers receive the original invocation and call the injected presentation capability. Provider secrets stay in the private settings workflow.

A refresh returns the resource snapshot it read. The presentation generation prevents an older request from overwriting a newer snapshot or error. An obsolete projection can finish without updating the screen. Current query and presentation failures propagate to the caller.
