# Swift index build artifacts

The editor's native SwiftPM index build omitted the generated Actions catalog and resource accessor from its output map. The Swift driver consequently selected relative paths for their dependency files, serialized diagnostics and partial modules.

Select the Swift Build backend through the workspace .sourcekit-lsp/config.json configuration. Verify that both generated inputs have explicit outputs under the ignored build tree. Move existing loose intermediates to .build without replacing live compiler outputs. Repair the current native cache for the two missing entries and verify both paths against the Swift driver job plan. The editor can regenerate this cache.

Keep the root compiler patterns in .gitignore. A pre-commit check in scripts/checks and the engineering entry point in scripts/check.sh must reject forcibly tracked root artifacts while permitting their removal. Document activation and scope in scripts/README.md. Verify ordinary staging, forced staging and staged removal in a temporary Git repository.
