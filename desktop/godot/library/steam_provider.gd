extends "res://library/content_provider.gd"
## Future optional Workshop backend. Offline builds never contact Steam.
## A Steam implementation must verify installed data before publishing entries.

func entries() -> Array:
	return []
