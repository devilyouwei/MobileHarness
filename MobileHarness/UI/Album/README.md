# Album window

AlbumBrowser owns the Home album window's selection, grid cursor, scroll anchor and local video player. UIAlbumContainer retains the browser independently of the settings album route.

The root mounts the browser alongside Camera. Minimization preserves the selection and pauses playback. Grid taps use the existing typed album input. The Settings route owns its own navigation and selection.

Photo selection decodes a bounded display image, then waits for the detail view to mount. Video selection creates a local player and waits for actual playback. Replacing the selection retires the previous request and player. Returning to the grid retains loaded items. Close discards the window session.
