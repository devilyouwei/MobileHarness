# Album media requests

[UIAlbumContainer](UIAlbumContainer.swift) publishes the typed requests and replies for listing, importing, exporting and deleting media. It retains the manual page's list, paging cursor, mutation and operation status. Stopping the UI scope cancels pending work and invalidates the request channel.

The [Album App](../../Actions/Tree/Album/README.md) owns the page, collaborative window and window selection. The window service retains its browser, playback and zoom independently of page navigation. Both surfaces use the same media store through their injected ports.
