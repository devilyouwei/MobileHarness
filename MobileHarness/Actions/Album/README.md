# Album actions

AlbumModule binds library queries and window controls to one AlbumWindowService. Callers use collected media IDs to move from a page of results to a photo or video in the Home album window.

Album.Library.list scans the collected MediaStore index in descending date and ID order. It filters before counting, returns ten items by default and at most twenty per page and binds the continuation to the media kind and last returned record. AlbumQuery reserves semantic text, keywords, a time interval and sort order. Unsupported clauses fail validation.

Album.Window opens the singleton Home window, selects collected media by ID and controls playback through the UI browser. Reading originals and resolving video URLs use MediaStore membership checks. Presentation and playback acknowledgments precede success. Minimize pauses playback. Close releases the selection. The settings album continues to use its internal attachment-based capability.
