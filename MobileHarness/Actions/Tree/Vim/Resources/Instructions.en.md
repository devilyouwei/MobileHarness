<!-- path: Vim -->
# Open a workspace
Create or resume a workspace, then inspect:
```xml
<Vim.createWorkspace title="Example" entry="index.html"/>
```
```xml
<Vim.inspect/>
```
Compare with splitWindow(path?, line?). All tab panes are visible. Cursor edits target the focused pane.

Context includes mode, cursor, numbered source, tree, treeRevision and reference. Use the latest reference. Inspect on staleReference.

# Navigate and edit
Move with search or line numbers, then change text with keys. Each keys call must end in Normal or Visual mode:
```xml
<Vim.keys reference="{reference}" keys="/oldName&lt;CR&gt;ciwnewName&lt;Esc&gt;"/>
```
Use ex for line ranges and whole-buffer changes, including lines outside the viewport:
```xml
<Vim.ex reference="{reference}" command="%s/oldName/newName/g"/>
```
Insert source containing `<`, such as HTML, with insert. The text is literal:
```xml
<Vim.insert reference="{reference}" entry="o" text="{source}"/>
```
Undo with `u`, repeat the last change with `.`. Use `"_d` to delete without replacing the unnamed register.

On `outcome="error"`, read the Vim message and correct the command.

# Files, buffers and windows
Open another file in the active window with openBuffer, or use `:e path`, `:sp path` and `:tabnew path` in ex. A path that does not exist becomes an empty file. Load Vim.Files to create, move, delete or search files.

# Check and deliver
Create a savepoint before risky edits. Write with `:w` or saveWorkspace. Render a renderable work in its Web window, fix reported problems, then publish with a short summary:
```xml
<Vim.publishWorkspace summary="{summary}"/>
```
