@tool
extends EditorPlugin
## Registers the shader globals that radiance.gdshaderinc reads.

const GLOBALS: Dictionary[String, Dictionary] = {
	"radiance_bounce": {"type": "sampler2D", "value": ""},
	"radiance_visibility": {"type": "sampler2D", "value": ""},
	"radiance_emitters": {"type": "sampler2D", "value": ""},
	"radiance_intensity": {"type": "float", "value": -1.0},
}


func _enable_plugin() -> void:
	for key: String in GLOBALS:
		ProjectSettings.set_setting("shader_globals/" + key, GLOBALS[key])
	ProjectSettings.save()


func _disable_plugin() -> void:
	for key: String in GLOBALS:
		ProjectSettings.set_setting("shader_globals/" + key, null)
	ProjectSettings.save()
