extends "res://library/content_provider.gd"

const ROOT := "res://content"

func entries() -> Array:
	var result := []
	for kind in KINDS:
		result.append_array(scan(ROOT.path_join(kind+"s"),kind,"builtin"))
	var projects := scan(ROOT.path_join("projects"), "project", "builtin")
	const ORDER := ["vienna_recital","studio_session","abyssal_chimes","air_on_g_transformed","neo_gamelan_ritual"]
	projects.sort_custom(func(a,b): return ORDER.find(a.id)<ORDER.find(b.id))
	result.append_array(projects)
	return result
